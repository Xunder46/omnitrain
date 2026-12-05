// Plan 344 P1 — the live list order equals the order a reload derives
// (Scenarios S-34401..S-34403 of
// `docs/plans/2026-11-29-344-live-order-matches-saved-order-plan/
// 2026-11-29-344-live-order-matches-saved-order-plan.md`). Plain `test()`
// only: a Hive write inside `testWidgets` hangs (FakeAsync never advances
// real time). Each scenario runs through `harnessFactories`, so Mock and
// Hive must end identical.
//
// Every scenario asserts the order the screen derives from state
// (`topLevelOrder` / `blockOrder` below, copied from
// `test/move_exercise_to_test.dart`), once live and once after
// `loadSessionData()`, and asserts the two are equal.
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/models/routine_session_manifest.dart';
import 'package:omnitrain/data/models/models.dart';
import 'package:omnitrain/data/repositories/workout_repository.dart';
import 'package:omnitrain/state/workout/workout_state.dart';

import 'helpers/repository_harness.dart';

/// [count] set+load+reps exercises of the seed catalog, in catalog order.
Future<List<Exercise>> _pickSetLoadReps(
  WorkoutRepository repo,
  int count,
) async {
  final exercises = (await repo.getExercises())
      .where(
        (e) =>
            e.capabilities.contains('sets') &&
            e.capabilities.contains('load') &&
            e.capabilities.contains('reps'),
      )
      .take(count)
      .toList();
  expect(
    exercises.length,
    count,
    reason: 'the seed catalog must hold $count set+load+reps exercises',
  );
  return exercises;
}

/// A fresh live resistance session with one segment.
Future<({WorkoutState workoutState, String segmentId})> _session(
  WorkoutRepository repo,
) async {
  final workoutState = WorkoutState(repo);
  await workoutState.createNewSession(modality: 'resistance_lifting');
  return (
    workoutState: workoutState,
    segmentId: workoutState.segments.single.id,
  );
}

/// A session populated the way a routine start populates it (`lib/state/
/// workout/session_core_io.dart` `populateSessionFromManifest`): one session
/// segment and one session block per template block. Two template blocks —
/// the first holds exercises 0 and 1, the second holds exercises 2 and 3 —
/// and exercise 4 is left for the test to add loose. The state runs on a
/// clock that advances one millisecond per read, so the effort ids the two
/// segments mint within the same wall-clock millisecond stay distinct.
Future<({WorkoutState workoutState, List<Exercise> exercises})> _routineSession(
  WorkoutRepository repo,
) async {
  final exercises = await _pickSetLoadReps(repo, 5);
  var tick = 0;
  final workoutState = WorkoutState(
    repo,
    clock: () => DateTime.fromMillisecondsSinceEpoch(1700000000000 + tick++),
  );
  await workoutState.createNewSession(modality: 'resistance_lifting');
  await workoutState.populateSessionFromManifest(
    RoutineSessionManifest(
      template: WorkoutTemplate(
        id: 'tmpl-344',
        name: 'Two Blocks',
        createdAtMs: 1000,
        updatedAtMs: 1000,
      ),
      segments: [
        SessionSegmentEntry(
          segment: TemplateSegment(
            id: 'tseg-344-a',
            templateId: 'tmpl-344',
            orderIndex: 0,
            segmentType: 'mixed',
            name: 'Block One',
            createdAtMs: 1000,
            updatedAtMs: 1000,
          ),
          exercises: [
            SessionExerciseEntry(
              exercise: exercises[0],
              effortKind: 'set',
              setCount: 1,
              targets: [],
            ),
            SessionExerciseEntry(
              exercise: exercises[1],
              effortKind: 'set',
              setCount: 1,
              targets: [],
            ),
          ],
        ),
        SessionSegmentEntry(
          segment: TemplateSegment(
            id: 'tseg-344-b',
            templateId: 'tmpl-344',
            orderIndex: 1,
            segmentType: 'mixed',
            name: 'Block Two',
            createdAtMs: 1000,
            updatedAtMs: 1000,
          ),
          exercises: [
            SessionExerciseEntry(
              exercise: exercises[2],
              effortKind: 'set',
              setCount: 1,
              targets: [],
            ),
            SessionExerciseEntry(
              exercise: exercises[3],
              effortKind: 'set',
              setCount: 1,
              targets: [],
            ),
          ],
        ),
      ],
    ),
  );
  return (workoutState: workoutState, exercises: exercises);
}

/// The top-level ids — every block plus every loose exercise — in the order
/// the session screen derives them from state (`workout_session_screen.dart`
/// `_buildNonRollingTopLevelItems`): sorted by the top-level place
/// (`topLevelOrderIndex ?? orderIndex` for a block, the row's
/// `topLevelOrderIndex ?? executionOrder` for an exercise), a loose exercise
/// before a block on a tie, then id.
List<String> topLevelOrder(WorkoutState state) {
  final items =
      <(String, bool, int)>[
        for (final block in state.getSessionBlocks())
          (block.id, true, block.topLevelOrderIndex ?? block.orderIndex),
        for (final row in state.getExercisesWithEntries())
          if (row['blockId'] == null)
            (
              row['id'] as String,
              false,
              (row['topLevelOrderIndex'] as int?) ??
                  (row['executionOrder'] as int? ?? 0),
            ),
      ]..sort((a, b) {
        final byPlace = a.$3.compareTo(b.$3);
        if (byPlace != 0) return byPlace;
        if (a.$2 != b.$2) return a.$2 ? 1 : -1;
        return a.$1.compareTo(b.$1);
      });
  return [for (final item in items) item.$1];
}

/// The ids of [blockId]'s exercises in the order the screen sorts a block's
/// list (`_sortExercisesForBlock`): block order, then the top-level place
/// the same way, then id.
List<String> blockOrder(WorkoutState state, String blockId) {
  int placeOf(Map<String, dynamic> row, String key) =>
      (row[key] as int?) ?? (row['executionOrder'] as int? ?? 0);
  final rows =
      [
        for (final row in state.getExercisesWithEntries())
          if (row['blockId'] == blockId) row,
      ]..sort((a, b) {
        final byBlock = placeOf(
          a,
          'blockOrderIndex',
        ).compareTo(placeOf(b, 'blockOrderIndex'));
        if (byBlock != 0) return byBlock;
        final byTop = placeOf(
          a,
          'topLevelOrderIndex',
        ).compareTo(placeOf(b, 'topLevelOrderIndex'));
        if (byTop != 0) return byTop;
        return (a['id'] as String).compareTo(b['id'] as String);
      });
  return [for (final row in rows) row['id'] as String];
}

void _scenarios(WorkoutRepository Function() repoOf) {
  test(
    'S-34401 a loose exercise added after a block stays behind it',
    () async {
      final repo = repoOf();
      final (:workoutState, :segmentId) = await _session(repo);
      final exercises = await _pickSetLoadReps(repo, 3);
      final a = await workoutState.addExerciseToSession(exercises[0]);
      final x = await workoutState.addExerciseToSession(exercises[1]);
      final blockId = await workoutState.addSessionBlock(name: 'Superset');
      await workoutState.assignEffortToBlock(x, blockId);
      final b = await workoutState.addExerciseToSession(exercises[2]);
      final expected = [a, blockId, b];

      expect(
        topLevelOrder(workoutState),
        expected,
        reason: 'S-34401 the live list reads A, block, B ($segmentId)',
      );
      await workoutState.loadSessionData();
      expect(
        topLevelOrder(workoutState),
        expected,
        reason: 'S-34401 the reloaded list reads A, block, B too',
      );
    },
  );

  test(
    'S-34402 an exercise assigned to a block keeps its block place',
    () async {
      final repo = repoOf();
      final (:workoutState, :segmentId) = await _session(repo);
      final exercises = await _pickSetLoadReps(repo, 3);
      // P, Q, R are added loose, then assigned R first, P, Q: the
      // assignment order differs from the add order on purpose, so the
      // store's block places (R 0, P 1, Q 2) differ from a rebuilt effort's
      // fallback places (orderIndex 0, 1, 2) — an assignment that drops the
      // store's blockOrderIndex is seen.
      final p = await workoutState.addExerciseToSession(exercises[0]);
      final q = await workoutState.addExerciseToSession(exercises[1]);
      final r = await workoutState.addExerciseToSession(exercises[2]);
      final blockId = await workoutState.addSessionBlock(name: 'Superset');
      await workoutState.assignEffortToBlock(r, blockId);
      await workoutState.assignEffortToBlock(p, blockId);
      await workoutState.assignEffortToBlock(q, blockId);
      final expected = [r, p, q];

      expect(
        blockOrder(workoutState, blockId),
        expected,
        reason: 'S-34402 the block reads R, P, Q live ($segmentId)',
      );
      await workoutState.loadSessionData();
      expect(
        blockOrder(workoutState, blockId),
        expected,
        reason: 'S-34402 the reloaded block reads R, P, Q too',
      );
    },
  );

  test('S-34403 a loose exercise on a routine session reads last', () async {
    final repo = repoOf();
    final (:workoutState, :exercises) = await _routineSession(repo);
    final loose = await workoutState.addExerciseToSession(exercises[4]);

    final live = topLevelOrder(workoutState);
    expect(
      live.last,
      loose,
      reason: 'S-34403 the loose exercise reads last live',
    );
    await workoutState.loadSessionData();
    final reloaded = topLevelOrder(workoutState);
    expect(
      reloaded,
      live,
      reason: 'S-34403 the reloaded order equals the live order',
    );
    expect(
      reloaded.last,
      loose,
      reason: 'S-34403 the loose exercise reads last reloaded',
    );
  });
}

void main() {
  for (final factory in harnessFactories) {
    final harness = factory();
    group('live order matches saved (${harness.name})', () {
      late WorkoutRepository repo;
      setUp(() async => repo = await harness.open());
      tearDown(() async => harness.close());
      _scenarios(() => repo);
    });
  }
}
