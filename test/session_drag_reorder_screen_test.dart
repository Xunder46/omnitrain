// Plan 343 P3b — the drag screen tests (S-34306..S-34312 of
// docs/plans/2026-11-28-343-session-drag-reorder-plan/
// 2026-11-28-343-session-drag-reorder-plan.md): every session exercise card
// carries a drag handle and dropping it reorders the list the screen shows.
//
// Mock repository only (no Hive, no real Future.delayed — FakeAsync). Plain
// pump frames everywhere: the live screen holds a 1 s periodic ticker
// whenever it is not in edit mode, so `pumpAndSettle` would chase it forever
// (the rule `test/session_list_progress_test.dart` works by). The order on
// screen is read as the vertical order of the exercise names, never through
// state; stored indices are read from `getExercisesWithEntries()` only where
// a scenario names them.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/services/session_summary_service.dart';
import 'package:omnitrain/data/models/models.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';
import 'package:omnitrain/features/session/rest_timer_strip.dart';
import 'package:omnitrain/features/session/workout_session_screen.dart';
import 'package:omnitrain/state/routine/routine_state.dart';
import 'package:omnitrain/state/settings/settings_state.dart';
import 'package:omnitrain/state/workout/workout_state.dart';
import 'package:omnitrain/widgets/exercise/omni_exercise_row.dart';
import 'package:omnitrain/widgets/layout/omni_block_card.dart';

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

Future<MockWorkoutRepository> _freshRepo() async {
  final repo = MockWorkoutRepository();
  await repo.initialize();
  // Same suppression other session harnesses apply: first-run coach marks
  // would sit over the detail view's controls in S-34309.
  await repo.setPreferenceBool('hint_seen_exercise_info', true);
  await repo.setPreferenceBool('hint_seen_exercise_notes', true);
  return repo;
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
Future<_Deps> _looseSession({int count = 3}) async {
  final repo = await _freshRepo();
  final d = await _baseDeps(repo);
  await d.workoutState.createNewSession(modality: 'resistance_lifting');
  final efforts = <_Effort>[
    for (final exercise in await _pickExercises(repo, count))
      (
        id: await d.workoutState.addExerciseToSession(exercise),
        name: exercise.name,
      ),
  ];
  return (
    workoutState: d.workoutState,
    routineState: d.routineState,
    settingsState: d.settingsState,
    repo: repo,
    efforts: efforts,
    blockId: null,
    blockIds: const <String>[],
  );
}

/// [loose A, Block(P, Q, ...), loose B]: the recipe the moveExerciseTo test
/// used for a block sitting between two loose exercises (S-34303): A and the
/// block's [blockSize] exercises are added, the block takes the place after
/// the standalone exercises, its exercises are assigned to it, then B lands
/// behind the block.
Future<_Deps> _blockBetweenSession({int blockSize = 2}) async {
  final repo = await _freshRepo();
  final d = await _baseDeps(repo);
  await d.workoutState.createNewSession(modality: 'resistance_lifting');
  final exercises = await _pickExercises(repo, blockSize + 2);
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
    repo: repo,
    efforts: efforts,
    blockId: blockId,
    blockIds: const <String>[],
  );
}

/// A rolling session with [blockCount] blocks, one exercise in each: the
/// rolling list has no top-level rows, only block cards.
Future<_Deps> _rollingSession({int blockCount = 2}) async {
  final repo = await _freshRepo();
  final d = await _baseDeps(repo);
  await d.workoutState.createNewSession(isRolling: true);
  final exercises = await _pickExercises(repo, blockCount);
  final blockIds = <String>[
    for (var i = 0; i < blockCount; i++) await d.workoutState.addSessionBlock(),
  ];
  final efforts = <_Effort>[];
  for (var i = 0; i < blockCount; i++) {
    final effortId = await d.workoutState.addExerciseToSession(exercises[i]);
    await d.workoutState.assignEffortToBlock(effortId, blockIds[i]);
    efforts.add((id: effortId, name: exercises[i].name));
  }
  return (
    workoutState: d.workoutState,
    routineState: d.routineState,
    settingsState: d.settingsState,
    repo: repo,
    efforts: efforts,
    blockId: null,
    blockIds: blockIds,
  );
}

int _pumpCounter = 0;

Future<void> _pumpSessionList(
  WidgetTester tester,
  _Deps d, {
  bool editMode = false,
}) async {
  await tester.binding.setSurfaceSize(_surface);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  // A unique root key per fixture: pumpWidget updates (not unmounts) a root
  // whose runtimeType and key match, so a second fixture in the same test
  // would otherwise reuse the first screen's element and its cached
  // exercises (the session_list_progress_test rule).
  _pumpCounter++;
  await tester.pumpWidget(
    KeyedSubtree(
      key: ValueKey('p343-$_pumpCounter'),
      child: MaterialApp(
        home: WorkoutSessionScreen(
          workoutState: d.workoutState,
          routineState: d.routineState,
          sessionSummaryService: SessionSummaryService(d.repo),
          timerAlertService: FakeTimerAlertService(),
          settingsState: d.settingsState,
          editMode: editMode,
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

/// Pumps until [finder] is on stage, so a screen transition decides its own
/// length without a real delay.
Future<void> _pumpUntil(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 15; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    if (finder.evaluate().isNotEmpty) return;
  }
  fail('the expected widget never showed: $finder');
}

Rect _rowRect(WidgetTester tester, String name) => tester.getRect(
  find
      .ancestor(of: find.text(name), matching: find.byType(OmniExerciseRow))
      .first,
);

double _y(WidgetTester tester, String name) =>
    tester.getTopLeft(find.text(name)).dy;

/// The names in the vertical order the screen shows them.
List<String> _screenOrder(WidgetTester tester, List<String> names) {
  final placed = [for (final name in names) (name: name, y: _y(tester, name))]
    ..sort((a, b) => a.y.compareTo(b.y));
  return [for (final placed in placed) placed.name];
}

/// The drag that moves a row down past its neighbour: the dragged row's
/// centre must cross the neighbour's centre. Measured, not assumed — the
/// block card is far taller than a row.
double _oneDown(Rect dragged, Rect neighbour, {double slack = 6}) =>
    neighbour.center.dy - dragged.center.dy + slack;

/// The names' stored top-level places, keyed by name so two identical
/// fixtures with different ids compare directly.
Map<String, int> _storedTopPlaces(_Deps d) {
  final out = <String, int>{};
  for (final row in d.workoutState.getExercisesWithEntries()) {
    if (row['blockId'] != null) continue;
    out[row['name'] as String] =
        (row['topLevelOrderIndex'] as int?) ??
        (row['executionOrder'] as int? ?? 0);
  }
  return out;
}

/// A drop calls `moveExerciseTo`, which awaits the Mock store; plain frames
/// let the move, the reload and the reorder animation finish. The settle
/// frames before `up()` let the drag proxy catch up with the pointer, so the
/// release maps the final pointer position deterministically.
Future<void> _dragHandle(WidgetTester tester, Finder handle, Offset by) async {
  final gesture = await tester.startGesture(tester.getCenter(handle));
  await tester.pump(const Duration(milliseconds: 50));
  await gesture.moveBy(Offset(0, by.dy / 2));
  await tester.pump(const Duration(milliseconds: 50));
  await gesture.moveBy(Offset(0, by.dy / 2));
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  await gesture.up();
  await _pumpFrames(tester);
}

/// Drags [from]'s handle down past [below] in one gesture. The release maps
/// the pointer through the layout while the other rows shift mid-drag, so
/// the two-place drop needs the pointer well past the last neighbour's slot
/// — measured: the proven release point sits 114 px below that row's bottom
/// edge (at +54 px the drop still lands only one place).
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

void main() {
  testWidgets('S-34306 three loose exercises: every card has a handle and '
      'dragging A past C reorders the list to B, C, A', (tester) async {
    final d = await _looseSession();
    final (a, b, c) = (d.efforts[0], d.efforts[1], d.efforts[2]);
    await _pumpSessionList(tester, d);

    expect(_dragOf(a.id), findsOneWidget);
    expect(_dragOf(b.id), findsOneWidget);
    expect(_dragOf(c.id), findsOneWidget);
    expect(
      _screenOrder(tester, [a.name, b.name, c.name]),
      [a.name, b.name, c.name],
      reason: 'fixture: the three loose exercises in the order added',
    );

    await _dragLooseDown(tester, from: a, below: [b, c]);

    expect(_screenOrder(tester, [a.name, b.name, c.name]), [
      b.name,
      c.name,
      a.name,
    ]);
  });

  testWidgets('S-34307 dragging P below Q reorders the block only', (
    tester,
  ) async {
    final d = await _blockBetweenSession();
    final (a, p, q, b) = (
      d.efforts[0],
      d.efforts[1],
      d.efforts[2],
      d.efforts[3],
    );
    await _pumpSessionList(tester, d);

    final blockTop = tester.getRect(find.byType(OmniBlockCard)).top;
    expect(_y(tester, a.name), lessThan(blockTop));
    expect(_y(tester, p.name), lessThan(_y(tester, q.name)));
    expect(
      _y(tester, b.name),
      greaterThan(blockTop),
      reason: 'fixture: B sits behind the block',
    );

    final dragBy = _oneDown(_rowRect(tester, p.name), _rowRect(tester, q.name));
    await _dragHandle(tester, _dragOf(p.id), Offset(0, dragBy));

    final blockAfter = tester.getRect(find.byType(OmniBlockCard));
    expect(
      _y(tester, q.name),
      lessThan(_y(tester, p.name)),
      reason: 'the block now shows Q above P',
    );
    expect(
      _y(tester, a.name),
      lessThan(blockAfter.top),
      reason: 'the loose A kept its place before the block',
    );
    expect(
      _y(tester, b.name),
      greaterThan(blockAfter.top),
      reason: 'the loose B kept its place behind the block',
    );
  });

  testWidgets('S-34307b dragging P down past R moves it two places inside '
      'the block: the block shows Q, R, P', (tester) async {
    final d = await _blockBetweenSession(blockSize: 3);
    final (a, p, q, r, b) = (
      d.efforts[0],
      d.efforts[1],
      d.efforts[2],
      d.efforts[3],
      d.efforts[4],
    );
    await _pumpSessionList(tester, d);

    final blockTop = tester.getRect(find.byType(OmniBlockCard)).top;
    expect(_y(tester, a.name), lessThan(blockTop));
    expect(_y(tester, q.name), greaterThan(_y(tester, p.name)));
    expect(_y(tester, r.name), greaterThan(_y(tester, q.name)));
    expect(
      _y(tester, b.name),
      greaterThan(blockTop),
      reason: 'fixture: the block holds P, Q, R in the order added, '
          'A before it and B behind it',
    );

    // Two row heights plus the gaps between them, measured: from P's centre
    // past R's bottom edge, the release window the two-place page drag of
    // S-34306 proved (the pointer must sit well past the last neighbour's
    // slot, because the rows shift mid-drag).
    final dragBy =
        (_rowRect(tester, r.name).bottom + 114) -
        _rowRect(tester, p.name).center.dy;
    await _dragHandle(tester, _dragOf(p.id), Offset(0, dragBy));

    final blockAfter = tester.getRect(find.byType(OmniBlockCard));
    expect(
      _screenOrder(tester, [p.name, q.name, r.name]),
      [q.name, r.name, p.name],
      reason: 'the two-place drop moved P behind R inside the block',
    );
    expect(
      _y(tester, a.name),
      lessThan(blockAfter.top),
      reason: 'the loose A kept its place before the block',
    );
    expect(
      _y(tester, b.name),
      greaterThan(blockAfter.top),
      reason: 'the loose B kept its place behind the block',
    );
  });

  testWidgets('S-34308 the block card has no handle and A dragged past it '
      'lands behind it', (tester) async {
    final d = await _blockBetweenSession();
    final (a, p, q, b) = (
      d.efforts[0],
      d.efforts[1],
      d.efforts[2],
      d.efforts[3],
    );
    await _pumpSessionList(tester, d);

    expect(
      find.byKey(Key('exercise_tile_drag_${d.blockId!}')),
      findsNothing,
      reason: 'a block card carries no drag handle',
    );
    expect(
      find.byType(ReorderableDragStartListener),
      findsNWidgets(4),
      reason: 'only the four exercise rows carry handles',
    );
    expect(
      _screenOrder(tester, [a.name, p.name, q.name, b.name]),
      [a.name, p.name, q.name, b.name],
      reason: 'fixture: A, the block (P, Q), then B',
    );

    // The release maps the pointer through the live-shifted layout; the
    // proven release window for landing between the block and B sits inside
    // the block card's lower half (measured: block centre + 85 px, with the
    // neighbouring +44 and +124 both no-ops).
    final block = tester.getRect(find.byType(OmniBlockCard));
    final dragBy = (block.center.dy + 85) - _rowRect(tester, a.name).center.dy;
    await _dragHandle(tester, _dragOf(a.id), Offset(0, dragBy));

    final blockAfter = tester.getRect(find.byType(OmniBlockCard));
    expect(
      _y(tester, a.name),
      greaterThan(blockAfter.top),
      reason: 'A landed behind the block',
    );
    expect(
      _y(tester, a.name),
      lessThan(_y(tester, b.name)),
      reason: 'A landed between the block and B, not past B',
    );
    expect(
      _y(tester, p.name),
      lessThan(_y(tester, q.name)),
      reason: 'the block kept P above Q',
    );
  });

  testWidgets('S-34309 the detail walks Next and Previous Set along the '
      'dragged order', (tester) async {
    final d = await _looseSession();
    final (a, b, c) = (d.efforts[0], d.efforts[1], d.efforts[2]);
    await _pumpSessionList(tester, d);

    await _dragLooseDown(tester, from: a, below: [b, c]);
    expect(_screenOrder(tester, [a.name, b.name, c.name]), [
      b.name,
      c.name,
      a.name,
    ]);

    await tester.tap(find.text(b.name).first);
    await _pumpUntil(tester, find.textContaining('Exercise 1 / 3'));
    expect(
      find.text(b.name),
      findsWidgets,
      reason: 'the detail is open on B, the dragged first exercise',
    );
    await tester.tap(find.byTooltip('Next'));
    await _pumpUntil(tester, find.textContaining('Exercise 2 / 3'));
    expect(
      find.text(c.name),
      findsWidgets,
      reason: 'Next walks the dragged order: B then C',
    );
    await tester.tap(find.byTooltip('Next'));
    await _pumpUntil(tester, find.textContaining('Exercise 3 / 3'));
    expect(
      find.text(a.name),
      findsWidgets,
      reason: 'Next reaches A, the dragged last exercise',
    );
    await tester.tap(find.byTooltip('Previous Set'));
    await _pumpUntil(tester, find.textContaining('Exercise 2 / 3'));
    expect(
      find.text(c.name),
      findsWidgets,
      reason: 'Previous walks back to C',
    );
  });

  testWidgets('S-34310 a logged set keeps its subtitle and done mark '
      'through a drag', (tester) async {
    final d = await _looseSession();
    final (a, b, c) = (d.efforts[0], d.efforts[1], d.efforts[2]);
    await d.workoutState.recordRestStart(a.id, 1);
    await _pumpSessionList(tester, d);

    expect(find.text('1 of 1 set'), findsOneWidget);
    expect(find.byKey(Key('exercise_tile_done_${a.id}')), findsOneWidget);

    await _dragLooseDown(tester, from: a, below: [b, c]);

    expect(_screenOrder(tester, [a.name, b.name, c.name]), [
      b.name,
      c.name,
      a.name,
    ]);
    expect(
      find.text('1 of 1 set'),
      findsOneWidget,
      reason: 'the logged set is keyed by effort id, not position',
    );
    expect(find.byKey(Key('exercise_tile_done_${a.id}')), findsOneWidget);
    expect(
      tester.widget<RestTimerStrip>(find.byType(RestTimerStrip)).visible,
      isTrue,
      reason: 'the recorded rest still holds: the rest strip stays',
    );
  });

  testWidgets('S-34311 Edit Session keeps the dragged order with Save '
      'Changes; a rolling list has handles only inside blocks', (tester) async {
    final d = await _looseSession();
    final (a, b, c) = (d.efforts[0], d.efforts[1], d.efforts[2]);
    await _pumpSessionList(tester, d, editMode: true);

    await _dragLooseDown(tester, from: a, below: [b, c]);

    expect(_screenOrder(tester, [a.name, b.name, c.name]), [
      b.name,
      c.name,
      a.name,
    ]);
    expect(find.text('Save Changes'), findsOneWidget);

    final rolling = await _rollingSession();
    await _pumpSessionList(tester, rolling);
    for (final row in rolling.workoutState.getExercisesWithEntries()) {
      expect(
        row['blockId'],
        isNotNull,
        reason: 'fixture: every rolling exercise sits in a block',
      );
    }
    expect(
      find.byType(ReorderableDragStartListener),
      findsNWidgets(rolling.efforts.length),
    );
    for (final effort in rolling.efforts) {
      expect(_dragOf(effort.id), findsOneWidget);
      expect(
        find.ancestor(
          of: _dragOf(effort.id),
          matching: find.byType(OmniBlockCard),
        ),
        findsOneWidget,
        reason: 'the handle lives inside a block card only',
      );
    }
  });

  testWidgets('S-34311b leaving Edit Session after a drag asks about unsaved '
      'changes; without a drag it leaves without asking', (tester) async {
    final d = await _looseSession();
    final (a, b, c) = (d.efforts[0], d.efforts[1], d.efforts[2]);
    await _pumpSessionList(tester, d, editMode: true);
    expect(
      find.widgetWithIcon(IconButton, Icons.arrow_back),
      findsOneWidget,
      reason: 'fixture: the list view header carries the back arrow',
    );

    await _dragLooseDown(tester, from: a, below: [b, c]);
    expect(_screenOrder(tester, [a.name, b.name, c.name]), [
      b.name,
      c.name,
      a.name,
    ]);

    // The drag is a structural change, so the back arrow asks about the
    // unsaved changes instead of popping straight away.
    await tester.tap(find.widgetWithIcon(IconButton, Icons.arrow_back));
    await _pumpUntil(tester, find.byKey(const Key('session-edit-unsaved-keep')));
    expect(
      find.byKey(const Key('session-edit-unsaved-keep')),
      findsOneWidget,
      reason: 'after a drag, back shows the unsaved-changes dialog',
    );

    // A second fresh pump, no drag: the same back tap pops without asking.
    final untouched = await _looseSession();
    await _pumpSessionList(tester, untouched, editMode: true);
    await tester.tap(find.widgetWithIcon(IconButton, Icons.arrow_back));
    await _pumpFrames(tester);
    expect(
      find.byKey(const Key('session-edit-unsaved-keep')),
      findsNothing,
      reason: 'no drag, no unsaved changes: back pops straight away',
    );
  });

  testWidgets('S-34312 the menu Move up and a drag of the same exercise end '
      'in the same order and stored indices', (tester) async {
    final menu = await _looseSession();
    final (a1, b1, c1) = (menu.efforts[0], menu.efforts[1], menu.efforts[2]);
    await _pumpSessionList(tester, menu);

    // The menu entrance animation runs ~300 ms; tapping the item before it
    // finishes misses the hit test (the move_exercise_test rule).
    await tester.tap(find.byKey(Key('exercise_tile_menu_${b1.id}')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(Key('exercise_tile_up_${b1.id}')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await _pumpFrames(tester);
    final menuOrder = _screenOrder(tester, [a1.name, b1.name, c1.name]);
    expect(menuOrder, [b1.name, a1.name, c1.name]);
    final menuPlaces = _storedTopPlaces(menu);

    final dragged = await _looseSession();
    final (a2, b2, c2) = (
      dragged.efforts[0],
      dragged.efforts[1],
      dragged.efforts[2],
    );
    await _pumpSessionList(tester, dragged);
    expect(
      _screenOrder(tester, [a2.name, b2.name, c2.name]),
      [a2.name, b2.name, c2.name],
      reason: 'fixture 2: the identical start order',
    );

    final dragBy = _oneDown(
      _rowRect(tester, a2.name),
      _rowRect(tester, b2.name),
    );
    await _dragHandle(tester, _dragOf(b2.id), Offset(0, -dragBy));

    expect(
      _screenOrder(tester, [a2.name, b2.name, c2.name]),
      menuOrder,
      reason: 'the drag ends in the same order the menu Move up did',
    );
    expect(
      _storedTopPlaces(dragged),
      menuPlaces,
      reason: 'both write paths renumber 0..n-1 the same way',
    );
    expect(
      menuPlaces.values.toSet(),
      {0, 1, 2},
      reason: 'every loose effort carries its own place',
    );
  });
}
