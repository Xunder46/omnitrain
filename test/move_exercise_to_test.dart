// Plan 343 P1 — `moveExerciseTo` moves an exercise to a position of the list
// it sits in (Scenarios S-34301..S-34304 and S-34306a of
// `docs/plans/2026-11-28-343-session-drag-reorder-plan/
// 2026-11-28-343-session-drag-reorder-plan.md`). Plain `test()` only: a Hive
// write inside `testWidgets` hangs (FakeAsync never advances real time).
// The ordering scenarios run through `harnessFactories`, so Mock and Hive
// must end identical; S-34304 counts the writes, so it runs on the recording
// Mock subclass only.
//
// Every ordering scenario asserts the order the screen derives from state
// (`topLevelOrder` / `blockOrder` below), never a hard-coded list and never
// the store's view: the in-memory cache the screen reads and the store can
// disagree (the lead's report), and this plan's tests must not depend on
// that disagreement.
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/models/routine_session_manifest.dart';
import 'package:omnitrain/data/models/models.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';
import 'package:omnitrain/data/repositories/workout_repository.dart';
import 'package:omnitrain/state/workout/workout_state.dart';

import 'helpers/repository_harness.dart';

/// A [MockWorkoutRepository] that counts the writes a move makes (S-34304).
class _RecordingRepo extends MockWorkoutRepository {
  int updateEffortCalls = 0;
  int updateSessionBlockCalls = 0;

  @override
  Future<void> updateEffort(SegmentEffort effort) async {
    updateEffortCalls++;
    await super.updateEffort(effort);
  }

  @override
  Future<void> updateSessionBlock(SessionBlock block) async {
    updateSessionBlockCalls++;
    await super.updateSessionBlock(block);
  }
}

typedef _Fixture = ({
  WorkoutState workoutState,
  WorkoutRepository repo,
  List<String> efforts,
  String segmentId,
});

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

/// A live resistance session with [count] set exercises added in order
/// A, B, C... — the fixture `test/move_exercise_test.dart` builds.
Future<_Fixture> _fixture(WorkoutRepository repo, {int count = 3}) async {
  final (:workoutState, :segmentId) = await _session(repo);
  final efforts = <String>[
    for (final e in await _pickSetLoadReps(repo, count))
      await workoutState.addExerciseToSession(e),
  ];
  return (
    workoutState: workoutState,
    repo: repo,
    efforts: efforts,
    segmentId: segmentId,
  );
}

/// A session populated the way a routine start populates it (`lib/state/
/// workout/session_core_io.dart` `populateSessionFromManifest`): one session
/// segment and one session block per template block. Two template blocks —
/// the first holds exercises 0 and 1, the second (of the second segment)
/// holds exercises 2 and 3 — and exercise 4 is left for the test to add
/// loose. The state runs on a clock that advances one millisecond per read,
/// so the effort ids the two segments mint within the same wall-clock
/// millisecond stay distinct.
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
        id: 'tmpl-343',
        name: 'Two Blocks',
        createdAtMs: 1000,
        updatedAtMs: 1000,
      ),
      segments: [
        SessionSegmentEntry(
          segment: TemplateSegment(
            id: 'tseg-343-a',
            templateId: 'tmpl-343',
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
            id: 'tseg-343-b',
            templateId: 'tmpl-343',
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

/// Reads the state back from the store, so the ids read in the order the
/// store's canonical sort holds them.
Future<void> _reload(_Fixture f) => f.workoutState.loadSessionData();

/// The stored top-level places of the list the state shows, read back from
/// the store: a block's own place for a block, the effort's `_topIn` for a
/// loose exercise.
Future<List<int>> _storedTopPlaces(_Fixture f) async {
  final stored = await f.repo.getSegmentEfforts(f.segmentId);
  final blocks = await f.repo.getSessionBlocks(
    f.workoutState.currentSession!.id,
  );
  int blockPlace(SessionBlock block) =>
      block.topLevelOrderIndex ?? block.orderIndex;
  return [
    for (final id in topLevelOrder(f.workoutState))
      blocks.any((block) => block.id == id)
          ? blockPlace(blocks.firstWhere((block) => block.id == id))
          : _topIn(stored, id),
  ];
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

/// The order after the item at [from] moves to [to] — what the list shows
/// after the equivalent `moveExerciseTo`.
List<String> _movedTo(List<String> order, int from, int to) {
  final expected = [...order];
  expected.insert(to, expected.removeAt(from));
  return expected;
}

int _topIn(List<SegmentEffort> stored, String id) =>
    stored.firstWhere((e) => e.id == id).topLevelOrderIndex!;

int _blockIn(List<SegmentEffort> stored, String id) =>
    stored.firstWhere((e) => e.id == id).blockOrderIndex!;

/// The stored indices of [e]: what a move may change and what must not move.
(int, int?, int?) _tripleOf(SegmentEffort e) =>
    (e.orderIndex, e.topLevelOrderIndex, e.blockOrderIndex);

/// The stored index triples of a stored list, positionally — two identical
/// fixtures build different ids, the indices they must end with are the same.
List<(int, int?, int?)> _indexTriples(List<SegmentEffort> stored) => [
  for (final e in stored) _tripleOf(e),
];

void _orderingScenarios(WorkoutRepository Function() repoOf) {
  test('S-34301 a loose exercise lands at the position given', () async {
    final f = await _fixture(repoOf());
    final (a, b, c) = (f.efforts[0], f.efforts[1], f.efforts[2]);

    final before = topLevelOrder(f.workoutState);
    final expected = _movedTo(before, 0, 2);

    expect(await f.workoutState.moveExerciseTo(a, 2), isTrue);
    expect(topLevelOrder(f.workoutState), expected);
    await _reload(f);
    final stored = await f.repo.getSegmentEfforts(f.segmentId);
    expect(
      [
        for (final id in [b, c, a]) _topIn(stored, id),
      ],
      [0, 1, 2],
      reason: 'S-34301 the moved group is renumbered 0..n-1',
    );

    // The same move through two moveExercise steps lands identically on a
    // second identical fixture: the order and the stored indices.
    final twin = await _fixture(repoOf());
    final a2 = twin.efforts[0];
    final twinExpected = _movedTo(topLevelOrder(twin.workoutState), 0, 2);
    expect(await twin.workoutState.moveExercise(a2, 1), isTrue);
    expect(await twin.workoutState.moveExercise(a2, 1), isTrue);
    expect(topLevelOrder(twin.workoutState), twinExpected);
    await _reload(twin);
    final twinStored = await twin.repo.getSegmentEfforts(twin.segmentId);
    expect(_indexTriples(twinStored), _indexTriples(stored));
  });

  test(
    'S-34302 inside a block the exercise lands at the position given',
    () async {
      final f = await _fixture(repoOf(), count: 4);
      final (p, q, r, loose) = (
        f.efforts[0],
        f.efforts[1],
        f.efforts[2],
        f.efforts[3],
      );
      final blockId = await f.workoutState.addSessionBlock(name: 'Superset');
      await f.workoutState.assignEffortToBlock(p, blockId);
      await f.workoutState.assignEffortToBlock(q, blockId);
      await f.workoutState.assignEffortToBlock(r, blockId);
      final looseTriple = _tripleOf(
        (await f.repo.getSegmentEfforts(
          f.segmentId,
        )).firstWhere((e) => e.id == loose),
      );
      final before = blockOrder(f.workoutState, blockId);
      expect(
        before,
        [p, q, r],
        reason:
            'S-34302 fixture precondition: the block holds P, Q, R in the '
            'order the screen shows them',
      );
      final expected = _movedTo(before, 2, 0);

      expect(await f.workoutState.moveExerciseTo(r, 0), isTrue);
      expect(blockOrder(f.workoutState, blockId), expected);
      await _reload(f);
      final stored = await f.repo.getSegmentEfforts(f.segmentId);
      expect(
        [for (final id in expected) _blockIn(stored, id)],
        [0, 1, 2],
        reason: 'S-34302 the moved group is renumbered 0..n-1',
      );
      expect(
        _tripleOf(stored.firstWhere((e) => e.id == loose)),
        looseTriple,
        reason: 'S-34302 exercises outside the block are unchanged',
      );
    },
  );

  test('S-34303 a loose exercise passes a block and lands behind it', () async {
    final repo = repoOf();
    // The block must sit between A and B: A, X, block, then B added after it.
    final (:workoutState, :segmentId) = await _session(repo);
    final exercises = await _pickSetLoadReps(repo, 3);
    final a = await workoutState.addExerciseToSession(exercises[0]);
    final x = await workoutState.addExerciseToSession(exercises[1]);
    final blockId = await workoutState.addSessionBlock(name: 'Superset');
    await workoutState.assignEffortToBlock(x, blockId);
    final b = await workoutState.addExerciseToSession(exercises[2]);
    final f = (
      workoutState: workoutState,
      repo: repo,
      efforts: [a, x, b],
      segmentId: segmentId,
    );
    final sessionId = workoutState.currentSession!.id;

    var before = topLevelOrder(workoutState);
    expect(
      before,
      containsAll([a, b, blockId]),
      reason: 'S-34303 fixture: A, the block and B are the top-level items',
    );

    // To the end: A passes the block and B.
    var expected = _movedTo(before, before.indexOf(a), 2);
    expect(await workoutState.moveExerciseTo(a, 2), isTrue);
    expect(topLevelOrder(workoutState), expected);

    // To index 1.
    before = topLevelOrder(workoutState);
    expected = _movedTo(before, before.indexOf(a), 1);
    expect(await workoutState.moveExerciseTo(a, 1), isTrue);
    expect(topLevelOrder(workoutState), expected);

    // A loose exercise onto the block's own index: the block shifts up one.
    before = topLevelOrder(workoutState);
    final blockIndex = before.indexOf(blockId);
    expected = _movedTo(before, before.indexOf(b), blockIndex);
    expect(await workoutState.moveExerciseTo(b, blockIndex), isTrue);
    expect(topLevelOrder(workoutState), expected);

    await _reload(f);
    expect(
      await _storedTopPlaces(f),
      [0, 1, 2],
      reason:
          'S-34303 the stored top-level places are consecutive 0..n-1 in the '
          'order the list shows',
    );
    final stored = await repo.getSegmentEfforts(segmentId);
    final blocks = await repo.getSessionBlocks(sessionId);
    expect(
      _topIn(stored, x),
      blocks.firstWhere((bl) => bl.id == blockId).topLevelOrderIndex,
      reason: 'S-34303 the block exercise carries the block top',
    );
  });

  test(
    'S-34306a a routine session keeps both segments through a move',
    () async {
      final repo = repoOf();
      final (:workoutState, :exercises) = await _routineSession(repo);
      final segments = workoutState.segments;
      expect(
        segments.length,
        3,
        reason:
            'S-34306a fixture: the live session\'s own segment plus one '
            'session segment per template block',
      );
      final blocks = workoutState.getSessionBlocks();
      expect(
        blocks.length,
        2,
        reason: 'S-34306a fixture: one session block per template block',
      );
      final firstBlock = blocks[0].id;
      final secondBlock = blocks[1].id;
      String effortOf(String exerciseId) =>
          workoutState.getExercisesWithEntries().firstWhere(
                (row) => row['exerciseId'] == exerciseId,
              )['id']
              as String;
      final third = effortOf(exercises[2].id);
      final fourth = effortOf(exercises[3].id);

      // A move inside the SECOND block — a block of the second segment —
      // reorders that block's list.
      final blockBefore = blockOrder(workoutState, secondBlock);
      expect(
        blockBefore,
        [third, fourth],
        reason:
            'S-34306a fixture: the second block holds its two exercises in the '
            'order the screen shows them',
      );
      final blockExpected = _movedTo(blockBefore, 0, 1);
      expect(await workoutState.moveExerciseTo(third, 1), isTrue);
      expect(blockOrder(workoutState, secondBlock), blockExpected);
      final storedSecond = await repo.getSegmentEfforts(segments[2].id);
      expect(
        [for (final id in blockExpected) _blockIn(storedSecond, id)],
        [0, 1],
        reason: 'S-34306a the moved group is renumbered 0..n-1',
      );

      // A top-level move of a loose exercise keeps both blocks and all their
      // exercises, and each block's exercises carry the block's new place.
      final loose = await workoutState.addExerciseToSession(exercises[4]);
      final before = topLevelOrder(workoutState);
      expect(
        before,
        containsAll([firstBlock, secondBlock, loose]),
        reason: 'S-34306a both blocks and the loose exercise are top-level',
      );
      int countIn(String blockId) => workoutState
          .getExercisesWithEntries()
          .where((row) => row['blockId'] == blockId)
          .length;
      final firstCount = countIn(firstBlock);
      final secondCount = countIn(secondBlock);
      expect(
        firstCount,
        2,
        reason: 'S-34306a fixture: the first block holds two exercises',
      );
      expect(
        secondCount,
        2,
        reason: 'S-34306a fixture: the second block holds two exercises',
      );

      // The loose exercise may already read first (it ties the first block's
      // place and a loose exercise sorts before a block): then drop it last.
      final to = before.indexOf(loose) == 0 ? before.length - 1 : 0;
      final expected = _movedTo(before, before.indexOf(loose), to);
      expect(await workoutState.moveExerciseTo(loose, to), isTrue);
      final after = topLevelOrder(workoutState);
      expect(after, expected);
      expect(
        after,
        containsAll([firstBlock, secondBlock]),
        reason: 'S-34306a both blocks survive the top-level move',
      );
      expect(countIn(firstBlock), firstCount);
      expect(countIn(secondBlock), secondCount);
      final rows = workoutState.getExercisesWithEntries();
      Set<int> topsOf(String blockId) => {
        for (final row in rows.where(
          (candidate) => candidate['blockId'] == blockId,
        ))
          row['topLevelOrderIndex'] as int,
      };
      expect(
        topsOf(firstBlock),
        {after.indexOf(firstBlock)},
        reason:
            "S-34306a the first block's exercises carry the block's new place",
      );
      expect(
        topsOf(secondBlock),
        {after.indexOf(secondBlock)},
        reason:
            "S-34306a the second block's exercises carry the block's new place",
      );
    },
  );

  test('S-34304 rejected moves return false and change nothing', () async {
    final f = await _fixture(repoOf());
    final (a, b, c) = (f.efforts[0], f.efforts[1], f.efforts[2]);
    final snapshot = _indexTriples(await f.repo.getSegmentEfforts(f.segmentId));

    expect(await f.workoutState.moveExerciseTo('no-such-effort', 0), isFalse);
    expect(await f.workoutState.moveExerciseTo(a, -1), isFalse);
    expect(await f.workoutState.moveExerciseTo(a, 3), isFalse);
    // toIndex == length is a plain reject: it fails at the range guard,
    // never reaches the move, so no error is left behind.
    expect(
      f.workoutState.error,
      isNull,
      reason:
          'S-34304 the toIndex == length reject leaves no error behind '
          '(a throw into the catch would set one)',
    );
    expect(await f.workoutState.moveExerciseTo(a, 0), isFalse);
    expect(await f.workoutState.moveExerciseTo(b, 1), isFalse);
    expect(await f.workoutState.moveExerciseTo(c, 2), isFalse);
    expect(
      f.workoutState.error,
      isNull,
      reason: 'S-34304 no rejected move leaves an error behind',
    );
    await _reload(f);
    expect(
      _indexTriples(await f.repo.getSegmentEfforts(f.segmentId)),
      snapshot,
    );

    // The same rejects inside a block.
    final g = await _fixture(repoOf());
    final blockId = await g.workoutState.addSessionBlock(name: 'Superset');
    for (final id in g.efforts) {
      await g.workoutState.assignEffortToBlock(id, blockId);
    }
    final blockSnapshot = _indexTriples(
      await g.repo.getSegmentEfforts(g.segmentId),
    );

    expect(await g.workoutState.moveExerciseTo('no-such-effort', 0), isFalse);
    expect(await g.workoutState.moveExerciseTo(g.efforts.first, -1), isFalse);
    expect(await g.workoutState.moveExerciseTo(g.efforts.first, 3), isFalse);
    expect(
      g.workoutState.error,
      isNull,
      reason:
          'S-34304 the in-block toIndex == length reject leaves no error '
          'behind (a throw into the catch would set one)',
    );
    expect(await g.workoutState.moveExerciseTo(g.efforts.first, 0), isFalse);
    expect(await g.workoutState.moveExerciseTo(g.efforts.last, 2), isFalse);
    await _reload(g);
    final after = await g.repo.getSegmentEfforts(g.segmentId);
    expect(_indexTriples(after), blockSnapshot);
    expect([for (final id in g.efforts) _blockIn(after, id)], [0, 1, 2]);
  });
}

void _writeCountScenarios(_RecordingRepo Function() repoOf) {
  test(
    'S-34304 a rejected move writes nothing, a loose move is one renumber',
    () async {
      final repo = repoOf();
      final f = await _fixture(repo);
      final a = f.efforts.first;

      for (final (id, to) in [
        ('no-such-effort', 0),
        (a, -1),
        (a, f.efforts.length),
        (a, 0),
      ]) {
        expect(
          await f.workoutState.moveExerciseTo(id, to),
          isFalse,
          reason: '$id -> $to is rejected',
        );
        expect(repo.updateEffortCalls, 0, reason: '$id -> $to wrote no effort');
        expect(
          repo.updateSessionBlockCalls,
          0,
          reason: '$id -> $to wrote no block',
        );
      }

      expect(await f.workoutState.moveExerciseTo(a, 2), isTrue);
      expect(
        repo.updateEffortCalls,
        lessThanOrEqualTo(f.efforts.length),
        reason: 'one renumber: at most one write per item of the list',
      );
      expect(repo.updateSessionBlockCalls, 0);
    },
  );

  test('S-34304 inside a block a successful move is one renumber', () async {
    final repo = repoOf();
    final f = await _fixture(repo);
    final blockId = await f.workoutState.addSessionBlock(name: 'Superset');
    for (final id in f.efforts) {
      await f.workoutState.assignEffortToBlock(id, blockId);
    }
    repo.updateEffortCalls = 0;
    repo.updateSessionBlockCalls = 0;

    expect(await f.workoutState.moveExerciseTo(f.efforts.last, 0), isTrue);
    expect(
      repo.updateEffortCalls,
      lessThanOrEqualTo(f.efforts.length),
      reason: 'one renumber of the block group',
    );
    expect(repo.updateSessionBlockCalls, 0);
  });
}

void main() {
  for (final factory in harnessFactories) {
    final harness = factory();
    group('moveExerciseTo (${harness.name})', () {
      late WorkoutRepository repo;
      setUp(() async => repo = await harness.open());
      tearDown(() async => harness.close());
      _orderingScenarios(() => repo);
    });
  }

  group('moveExerciseTo (Mock, writes counted)', () {
    late _RecordingRepo repo;
    setUp(() async {
      repo = _RecordingRepo();
      await repo.initialize();
    });
    _writeCountScenarios(() => repo);
  });
}
