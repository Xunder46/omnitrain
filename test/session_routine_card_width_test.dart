// Plan 342 — the exercise and block cards are the same width on the live
// session list and in the routine editor.
//
//   S-34203 the gap between the block card's edge and the exercise row's
//           edge is equal on both screens, and on both screens it is 12
//           plus the surface border width (the old session tile sat 28 +
//           border in, because the tile carried a 16 px side margin)
//   S-34204 a LOOSE session row keeps its 16 px side margin (left 16,
//           right 16), the padding the old margin used to supply
//
// Mock repository only (no Hive), no real timers (FakeAsync).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/constants/omni_theme.dart';
import 'package:omnitrain/core/services/session_summary_service.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';
import 'package:omnitrain/features/routine/routine_setup_screen.dart';
import 'package:omnitrain/features/session/workout_session_screen.dart';
import 'package:omnitrain/state/routine/routine_state.dart';
import 'package:omnitrain/state/settings/settings_state.dart';
import 'package:omnitrain/state/workout/workout_state.dart';
import 'package:omnitrain/widgets/exercise/omni_exercise_row.dart';
import 'package:omnitrain/widgets/layout/omni_block_card.dart';

import 'helpers/fake_preferences_service.dart';
import 'helpers/fake_timer_alert_service.dart';

const Size _surface = Size(390, 844);

Future<void> _setSurface(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(_surface);
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

// ── Session harness (copied from test/move_exercise_test.dart `_deps`) ──────

typedef _SessionDeps = ({
  WorkoutState workoutState,
  RoutineState routineState,
  SettingsState settingsState,
  MockWorkoutRepository repo,
  String looseExerciseName,
});

/// A live workout with two set exercises: the first moved into a block
/// named `Main Block`, the second left loose on the list.
Future<_SessionDeps> _sessionDeps() async {
  final repo = MockWorkoutRepository();
  await repo.initialize();
  final workoutState = WorkoutState(repo);
  final settingsState = SettingsState(repo, FakePreferencesService());
  await settingsState.initialize();
  await workoutState.createNewSession(modality: 'resistance_lifting');
  final exercises = (await repo.getExercises())
      .where(
        (e) =>
            e.capabilities.contains('sets') &&
            e.capabilities.contains('load') &&
            e.capabilities.contains('reps'),
      )
      .take(2)
      .toList();
  final inBlockId = await workoutState.addExerciseToSession(exercises[0]);
  await workoutState.addExerciseToSession(exercises[1]);
  final blockId = await workoutState.addSessionBlock(name: 'Main Block');
  await workoutState.assignEffortToBlock(inBlockId, blockId);
  return (
    workoutState: workoutState,
    routineState: RoutineState(repo),
    settingsState: settingsState,
    repo: repo,
    looseExerciseName: exercises[1].name,
  );
}

Future<void> _pumpSessionList(WidgetTester tester, _SessionDeps d) async {
  await _setSurface(tester);
  await tester.pumpWidget(
    MaterialApp(
      home: WorkoutSessionScreen(
        workoutState: d.workoutState,
        routineState: d.routineState,
        sessionSummaryService: SessionSummaryService(d.repo),
        timerAlertService: FakeTimerAlertService(),
        settingsState: d.settingsState,
      ),
    ),
  );
  for (var i = 0; i < 10; i++) {
    await tester.pump();
    if (find.text(d.looseExerciseName).evaluate().isNotEmpty) return;
  }
  fail('the session list did not render');
}

// ── Routine editor harness (copied from test/routine_back_to_exercise_test) ─

typedef _RoutineFixture = ({
  RoutineState routineState,
  WorkoutState workoutState,
  String exerciseName,
});

/// A routine with one block holding one exercise.
Future<_RoutineFixture> _routineFixture() async {
  final repo = MockWorkoutRepository();
  await repo.initialize();
  await repo.setPreferenceBool('hint_seen_exercise_info', true);
  await repo.setPreferenceBool('hint_seen_exercise_notes', true);
  final workoutState = WorkoutState(repo);
  final routineState = RoutineState(repo);
  routineState.setAutosaveEnabled(false);
  await routineState.createNewRoutine('Width Routine');
  final exercise = (await repo.getExercises()).firstWhere(
    (e) =>
        e.capabilities.contains('sets') &&
        e.capabilities.contains('load') &&
        e.capabilities.contains('reps'),
  );
  await routineState.addExerciseToRoutine(exercise, 'set');
  return (
    routineState: routineState,
    workoutState: workoutState,
    exerciseName: exercise.name,
  );
}

Future<void> _pumpRoutineEditor(WidgetTester tester, _RoutineFixture f) async {
  await _setSurface(tester);
  // Pre-existing, out of this test's scope: the editor's Focus Modality
  // dropdown overflows its row at a 390 px surface (it is never pumped this
  // narrow elsewhere). Layout still completes, so the overflow reports are
  // drained while pumping and the card geometry is measured afterwards.
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    if (details.exception.toString().contains('RenderFlex overflowed')) return;
    previous?.call(details);
  };
  try {
    await f.routineState.saveRoutine();
    final templateId = f.routineState.currentTemplate!.id;
    await tester.pumpWidget(
      MaterialApp(
        home: RoutineSetupScreen(
          routineState: f.routineState,
          workoutState: f.workoutState,
          templateId: templateId,
        ),
      ),
    );
    await tester.pumpAndSettle();
  } finally {
    FlutterError.onError = previous;
  }
}

// ── Measurements ─────────────────────────────────────────────────────────────

Rect _blockRect(WidgetTester tester) =>
    tester.getRect(find.byType(OmniBlockCard));

Rect _rowInsideBlock(WidgetTester tester) => tester.getRect(
  find
      .descendant(
        of: find.byType(OmniBlockCard),
        matching: find.byType(OmniExerciseRow),
      )
      .first,
);

void main() {
  testWidgets('S-34203 the block-to-row inset is the same on both screens '
      'and equals 12 + the surface border width', (tester) async {
    final d = await _sessionDeps();
    await _pumpSessionList(tester, d);
    final sessionBlock = _blockRect(tester);
    final sessionRow = _rowInsideBlock(tester);

    final f = await _routineFixture();
    await _pumpRoutineEditor(tester, f);
    final routineBlock = _blockRect(tester);
    final routineRow = _rowInsideBlock(tester);

    final sessionLeft = sessionRow.left - sessionBlock.left;
    final sessionRight = sessionBlock.right - sessionRow.right;
    final routineLeft = routineRow.left - routineBlock.left;
    final routineRight = routineBlock.right - routineRow.right;

    // The claim first: the two screens agree.
    expect(sessionLeft, routineLeft);
    expect(sessionRight, routineRight);

    // Then the number: the block card's 12 px padding plus the surface
    // border width (the old session tile sat 16 px further in).
    final expected = 12 + OmniTheme.surfaceBorderWidth;
    expect(sessionLeft, expected, reason: 'session list left inset');
    expect(sessionRight, expected, reason: 'session list right inset');
    expect(routineLeft, expected, reason: 'routine editor left inset');
    expect(routineRight, expected, reason: 'routine editor right inset');
  });

  testWidgets('S-34204 a loose session row keeps its 16 px side margins', (
    tester,
  ) async {
    final d = await _sessionDeps();
    await _pumpSessionList(tester, d);
    final loose = tester.getRect(
      find
          .ancestor(
            of: find.text(d.looseExerciseName),
            matching: find.byType(OmniExerciseRow),
          )
          .first,
    );
    expect(loose.left, 16, reason: 'loose row left margin');
    expect(390 - loose.right, 16, reason: 'loose row right margin');
  });
}
