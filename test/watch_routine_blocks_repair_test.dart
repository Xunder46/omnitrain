// The repair of the routine sessions the watch stored without blocks:
// `WatchRoutineBlocksRepair.run` and data-migration step 22.
//
// Plan: `docs/plans/2026-11-29-347-watch-routine-blocks-repair-plan/`
// `2026-11-29-347-watch-routine-blocks-repair-plan.md`. Scenario mapping:
//   S-34701 the importer-shaped loose session gets the routine's blocks
//   S-34702 the bridge-shaped loose session gets the routine's blocks
//   S-34703 a second run changes nothing; a session with a block is untouched
//   S-34704 phone-made ids, a free session, a gone template and unnameable
//           slot ids are left alone
//   S-34705 an effort no routine effort claims stays loose, placed last
//   S-34706 step 22 is the last step of both stores and repairs a seeded store
//   S-34707 an untagged session, a wrong exercise or kind, a wrong prefix
//   S-34708 the blocks carry the session's start as their stamp
//
// Plain `test()` only, over both stores through `harnessFactories`. Nothing is
// tapped or pumped: the fixture is seeded through the repository, the repair is
// called directly, and the store is read back.

import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/constants/block_types.dart';
import 'package:omnitrain/core/constants/data_version.dart';
import 'package:omnitrain/core/services/watch_routine_blocks_repair.dart';
import 'package:omnitrain/core/utils/logged_entry_rows.dart';
import 'package:omnitrain/data/models/models.dart';
import 'package:omnitrain/data/repositories/workout_repository.dart';

import 'helpers/repository_harness.dart';

const int _atMs = 1730000000000;

/// The routine of the plan's fixture: segment 0 `Push` with `eff-a`, `eff-b`;
/// segment 1 with no name and `eff-c`.
Future<void> _seedRoutine346(WorkoutRepository repository) async {
  await repository.createTemplate(
    WorkoutTemplate(
      id: 'tpl-346',
      name: 'Push and Pull',
      createdAtMs: _atMs,
      updatedAtMs: _atMs,
    ),
  );
  await repository.createTemplateSegment(
    TemplateSegment(
      id: 'seg-346-0',
      templateId: 'tpl-346',
      orderIndex: 0,
      segmentType: BlockTypes.strengthSets,
      name: 'Push',
      createdAtMs: _atMs,
      updatedAtMs: _atMs,
    ),
  );
  await repository.createTemplateSegment(
    TemplateSegment(
      id: 'seg-346-1',
      templateId: 'tpl-346',
      orderIndex: 1,
      segmentType: BlockTypes.strengthSets,
      name: null,
      createdAtMs: _atMs,
      updatedAtMs: _atMs,
    ),
  );
  const efforts = [
    ('eff-a', 'seg-346-0', 0, 'ex-bench'),
    ('eff-b', 'seg-346-0', 1, 'ex-squat'),
    ('eff-c', 'seg-346-1', 0, 'ex-row'),
  ];
  for (final (id, segmentId, order, exerciseId) in efforts) {
    await repository.createTemplateEffort(
      TemplateEffort(
        id: id,
        templateSegmentId: segmentId,
        orderIndex: order,
        effortKind: BlockTypes.set,
        exerciseId: exerciseId,
        createdAtMs: _atMs,
      ),
    );
  }
}

/// A session the watch brought to the phone before plan 346: one segment and
/// one loose effort per row of [effortIds] — effort `n` carries
/// `orderIndex = topLevelOrderIndex = n`, in order. [intent] and [templateId]
/// tag the session; a free session passes both null.
Future<void> _seedLoose(
  WorkoutRepository repository, {
  required String sessionId,
  required List<(String effortId, String exerciseId)> effortIds,
  String? intent,
  String? templateId,
}) async {
  await repository.createSession(
    TrainingSession(
      id: sessionId,
      ownerUserId: 'user-347',
      startedAtMs: _atMs,
      endedAtMs: _atMs + 3600000,
      createdAtMs: _atMs,
      updatedAtMs: _atMs,
      intent: intent,
      routineTemplateId: templateId,
    ),
  );
  await repository.createSegment(
    LoggedEntryRows.defaultSegment(
      id: 'segment-$sessionId',
      sessionId: sessionId,
      atMs: _atMs,
    ),
  );
  var order = 0;
  for (final (effortId, exerciseId) in effortIds) {
    await repository.createEffort(
      SegmentEffort(
        id: effortId,
        segmentId: 'segment-$sessionId',
        orderIndex: order,
        topLevelOrderIndex: order,
        effortKind: BlockTypes.set,
        exerciseId: exerciseId,
        createdAtMs: _atMs,
        updatedAtMs: _atMs,
      ),
    );
    order += 1;
  }
}

/// The importer-shaped ids of the plan's fixture: one per routine effort,
/// written the way the watch importer names a loose row.
List<(String, String)> _importerShaped(String sessionId) => [
  ('effort-$sessionId-sx-eff-a~tokw-ex-bench-set', 'ex-bench'),
  ('effort-$sessionId-sx-eff-b~tokw-ex-squat-set', 'ex-squat'),
  ('effort-$sessionId-sx-eff-c~tokw-ex-row-set', 'ex-row'),
];

/// The bridge-shaped ids of the plan's fixture: the wrist's own slot ids.
const List<(String, String)> _bridgeShaped = [
  ('sx-eff-a~tokw', 'ex-bench'),
  ('sx-eff-b~tokw', 'ex-squat'),
  ('sx-eff-c~tokw', 'ex-row'),
];

/// The session's blocks in their order.
Future<List<SessionBlock>> _blocks(
  WorkoutRepository repository,
  String sessionId,
) async =>
    [...await repository.getSessionBlocks(sessionId)]
      ..sort((a, b) => a.orderIndex.compareTo(b.orderIndex));

/// The efforts of the session's one segment, by id.
Future<Map<String, SegmentEffort>> _effortsOf(
  WorkoutRepository repository,
  String sessionId,
) async {
  final segments = await repository.getSessionSegments(sessionId);
  final efforts = <String, SegmentEffort>{};
  for (final segment in segments) {
    for (final effort in await repository.getSegmentEfforts(segment.id)) {
      efforts[effort.id] = effort;
    }
  }
  return efforts;
}

/// Seeds the routine and the importer-shaped loose session [sessionId] runs on.
Future<void> _seedS34701Fixture(
  WorkoutRepository repository,
  String sessionId,
) async {
  await _seedRoutine346(repository);
  await _seedLoose(
    repository,
    sessionId: sessionId,
    intent: 'routine',
    templateId: 'tpl-346',
    effortIds: _importerShaped(sessionId),
  );
}

void main() {
  test(
    'S-34701 the importer-shaped loose session gets the routine\'s blocks',
    () async {
      for (final factory in harnessFactories) {
        final harness = factory();
        final repository = await harness.open();
        try {
          await _seedS34701Fixture(repository, 's-1');
          await WatchRoutineBlocksRepair(repository).run();

          final blocks = await _blocks(repository, 's-1');
          expect(
            [for (final block in blocks) block.name],
            ['Push', 'Block 2'],
            reason: '${harness.name}: one block per routine segment with a run',
          );
          final efforts = await _effortsOf(repository, 's-1');
          final a = efforts['effort-s-1-sx-eff-a~tokw-ex-bench-set']!;
          final b = efforts['effort-s-1-sx-eff-b~tokw-ex-squat-set']!;
          final c = efforts['effort-s-1-sx-eff-c~tokw-ex-row-set']!;
          expect(a.blockId, blocks[0].id, reason: harness.name);
          expect(b.blockId, blocks[0].id, reason: harness.name);
          expect(
            a.blockOrderIndex,
            lessThan(b.blockOrderIndex!),
            reason: '${harness.name}: eff-a comes before eff-b in the routine',
          );
          expect(c.blockId, blocks[1].id, reason: harness.name);
          for (final effort in efforts.values) {
            expect(
              effort.blockId,
              isNotNull,
              reason: '${harness.name}: ${effort.id} is claimed by the routine',
            );
          }
        } finally {
          await harness.close();
        }
      }
    },
  );

  test(
    'S-34702 the bridge-shaped loose session gets the routine\'s blocks',
    () async {
      for (final factory in harnessFactories) {
        final harness = factory();
        final repository = await harness.open();
        try {
          await _seedRoutine346(repository);
          await _seedLoose(
            repository,
            sessionId: 's-1',
            intent: 'routine',
            templateId: 'tpl-346',
            effortIds: _bridgeShaped,
          );
          await WatchRoutineBlocksRepair(repository).run();

          final blocks = await _blocks(repository, 's-1');
          expect(
            [for (final block in blocks) block.name],
            ['Push', 'Block 2'],
            reason: '${harness.name}: one block per routine segment with a run',
          );
          final efforts = await _effortsOf(repository, 's-1');
          final a = efforts['sx-eff-a~tokw']!;
          final b = efforts['sx-eff-b~tokw']!;
          final c = efforts['sx-eff-c~tokw']!;
          expect(a.blockId, blocks[0].id, reason: harness.name);
          expect(b.blockId, blocks[0].id, reason: harness.name);
          expect(
            a.blockOrderIndex,
            lessThan(b.blockOrderIndex!),
            reason: '${harness.name}: eff-a comes before eff-b in the routine',
          );
          expect(c.blockId, blocks[1].id, reason: harness.name);
          for (final effort in efforts.values) {
            expect(
              effort.blockId,
              isNotNull,
              reason: '${harness.name}: ${effort.id} is claimed by the routine',
            );
          }
        } finally {
          await harness.close();
        }
      }
    },
  );

  test(
    'S-34703 a second run changes nothing; a session with a block is untouched',
    () async {
      for (final factory in harnessFactories) {
        final harness = factory();
        final repository = await harness.open();
        try {
          await _seedS34701Fixture(repository, 's-1');
          await WatchRoutineBlocksRepair(repository).run();
          final blockIds = [
            for (final block in await _blocks(repository, 's-1')) block.id,
          ];
          final effortBlockIds = {
            for (final entry in (await _effortsOf(repository, 's-1')).entries)
              entry.key: entry.value.blockId,
          };

          await WatchRoutineBlocksRepair(repository).run();
          expect(
            [for (final block in await _blocks(repository, 's-1')) block.id],
            blockIds,
            reason: '${harness.name}: the second run made no new block',
          );
          expect(
            {
              for (final entry in (await _effortsOf(repository, 's-1')).entries)
                entry.key: entry.value.blockId,
            },
            effortBlockIds,
            reason: '${harness.name}: the second run moved no effort',
          );

          await _seedLoose(
            repository,
            sessionId: 's-2',
            intent: 'routine',
            templateId: 'tpl-346',
            effortIds: const [
              ('sx-eff-a~t2', 'ex-bench'),
              ('sx-eff-b~t2', 'ex-squat'),
            ],
          );
          await repository.createSessionBlock(
            SessionBlock(
              id: 'block-keep',
              sessionId: 's-2',
              name: 'Keep',
              orderIndex: 0,
              topLevelOrderIndex: 0,
              createdAtMs: _atMs,
              updatedAtMs: _atMs,
            ),
          );
          await repository.assignEffortToBlock('sx-eff-a~t2', 'block-keep');

          await WatchRoutineBlocksRepair(repository).run();
          expect(
            [for (final block in await _blocks(repository, 's-2')) block.id],
            ['block-keep'],
            reason: '${harness.name}: a session with a block is never touched',
          );
          final s2 = await _effortsOf(repository, 's-2');
          expect(
            s2['sx-eff-a~t2']!.blockId,
            'block-keep',
            reason: '${harness.name}: the assigned effort stays assigned',
          );
          expect(
            s2['sx-eff-b~t2']!.blockId,
            isNull,
            reason: '${harness.name}: the loose effort stays loose',
          );
        } finally {
          await harness.close();
        }
      }
    },
  );

  test('S-34704 phone-made ids, a free session, a gone template and unnameable '
      'slot ids are left alone', () async {
    for (final factory in harnessFactories) {
      final harness = factory();
      final repository = await harness.open();
      try {
        await _seedRoutine346(repository);
        await _seedLoose(
          repository,
          sessionId: 's-a',
          intent: 'routine',
          templateId: 'tpl-346',
          effortIds: const [
            ('effort-1730000000000-0', 'ex-bench'),
            ('effort-1730000000000-1', 'ex-squat'),
          ],
        );
        await _seedLoose(
          repository,
          sessionId: 's-b',
          effortIds: const [('sx-eff-a~tokw', 'ex-bench')],
        );
        await _seedLoose(
          repository,
          sessionId: 's-c',
          intent: 'routine',
          templateId: 'tpl-gone',
          effortIds: const [('sx-eff-a~tokw', 'ex-bench')],
        );
        await _seedLoose(
          repository,
          sessionId: 's-d',
          intent: 'routine',
          templateId: 'tpl-346',
          effortIds: const [('sx-gone~tokw', 'ex-bench')],
        );
        await WatchRoutineBlocksRepair(repository).run();

        expect(
          await _blocks(repository, 's-a'),
          isEmpty,
          reason: '${harness.name}: (a) a phone-made effort id names no slot',
        );
        expect(
          await _blocks(repository, 's-b'),
          isEmpty,
          reason:
              '${harness.name}: (b) a free session is not a routine session',
        );
        expect(
          await _blocks(repository, 's-c'),
          isEmpty,
          reason: '${harness.name}: (c) a deleted template leaves the session',
        );
        expect(
          await _blocks(repository, 's-d'),
          isEmpty,
          reason: '${harness.name}: (d) sx-gone names no effort of the routine',
        );
        expect(
          (await _effortsOf(repository, 's-d'))['sx-gone~tokw']!.blockId,
          isNull,
          reason: '${harness.name}: (d) the effort stays loose',
        );
      } finally {
        await harness.close();
      }
    }
  });

  test(
    'S-34707 a session that is not tagged as a routine, an id of the wrong '
    'exercise or kind, and an id with the wrong prefix are left alone',
    () async {
      for (final factory in harnessFactories) {
        final harness = factory();
        final repository = await harness.open();
        try {
          await _seedRoutine346(repository);
          await _seedLoose(
            repository,
            sessionId: 's-e',
            templateId: 'tpl-346',
            effortIds: const [('sx-eff-a~tokw', 'ex-bench')],
          );
          await _seedLoose(
            repository,
            sessionId: 's-f',
            intent: 'routine',
            templateId: 'tpl-346',
            effortIds: const [
              ('effort-s-f-sx-eff-a~tokw-ex-other-set', 'ex-bench'),
            ],
          );
          await _seedLoose(
            repository,
            sessionId: 's-g',
            intent: 'routine',
            templateId: 'tpl-346',
            effortIds: const [
              ('legacy-s-g-sx-eff-a~tokw-ex-bench-set', 'ex-bench'),
            ],
          );
          await WatchRoutineBlocksRepair(repository).run();

          expect(
            await _blocks(repository, 's-e'),
            isEmpty,
            reason:
                '${harness.name}: (e) a template id alone is not a routine run',
          );
          expect(
            await _blocks(repository, 's-f'),
            isEmpty,
            reason: '${harness.name}: (f) the id ends with another exercise',
          );
          expect(
            await _blocks(repository, 's-g'),
            isEmpty,
            reason:
                '${harness.name}: (g) the id does not start with the session',
          );
        } finally {
          await harness.close();
        }
      }
    },
  );

  test('S-34708 the repaired blocks carry the session\'s own start as their '
      'stamp', () async {
    for (final factory in harnessFactories) {
      final harness = factory();
      final repository = await harness.open();
      try {
        await _seedS34701Fixture(repository, 's-1');
        await WatchRoutineBlocksRepair(repository).run();
        final blocks = await _blocks(repository, 's-1');
        expect(blocks, isNotEmpty, reason: harness.name);
        for (final block in blocks) {
          expect(block.createdAtMs, _atMs, reason: harness.name);
          expect(block.updatedAtMs, _atMs, reason: harness.name);
        }
      } finally {
        await harness.close();
      }
    }
  });

  test(
    'S-34705 an effort no routine effort claims stays loose, placed last',
    () async {
      for (final factory in harnessFactories) {
        final harness = factory();
        final repository = await harness.open();
        try {
          await _seedRoutine346(repository);
          await _seedLoose(
            repository,
            sessionId: 's-5',
            intent: 'routine',
            templateId: 'tpl-346',
            effortIds: [
              // The extra effort is stored first, at top-level place 0.
              ('effort-s-5-sx-gone~tokw-ex-bench-set', 'ex-bench'),
              ..._importerShaped('s-5'),
            ],
          );
          await WatchRoutineBlocksRepair(repository).run();

          final blocks = await _blocks(repository, 's-5');
          expect(blocks, hasLength(2), reason: harness.name);
          final efforts = await _effortsOf(repository, 's-5');
          expect(
            efforts['effort-s-5-sx-eff-a~tokw-ex-bench-set']!.blockId,
            blocks[0].id,
            reason: harness.name,
          );
          expect(
            efforts['effort-s-5-sx-eff-b~tokw-ex-squat-set']!.blockId,
            blocks[0].id,
            reason: harness.name,
          );
          expect(
            efforts['effort-s-5-sx-eff-c~tokw-ex-row-set']!.blockId,
            blocks[1].id,
            reason: harness.name,
          );
          final extra = efforts['effort-s-5-sx-gone~tokw-ex-bench-set']!;
          expect(
            extra.blockId,
            isNull,
            reason:
                '${harness.name}: the extra effort is claimed by no routine '
                'effort',
          );
          expect(
            extra.topLevelOrderIndex,
            2,
            reason:
                '${harness.name}: the extra effort is placed after the '
                'blocks',
          );
        } finally {
          await harness.close();
        }
      }
    },
  );

  test('S-34706 step 22 is the last step of both stores and repairs a seeded '
      'store', () async {
    for (final factory in harnessFactories) {
      final harness = factory();
      final repository = await harness.open();
      try {
        final steps =
            (repository as dynamic).dataMigrationStepsForTest()
                as List<DataMigrationStep>;
        expect(steps.last.targetVersion, 22, reason: harness.name);
        expect(
          steps.last.name,
          'repairWatchRoutineBlocks',
          reason: harness.name,
        );

        await _seedS34701Fixture(repository, 's-1');
        await steps.last.run();

        final blocks = await _blocks(repository, 's-1');
        expect(
          [for (final block in blocks) block.name],
          ['Push', 'Block 2'],
          reason: '${harness.name}: the step repairs the loose session',
        );
      } finally {
        await harness.close();
      }
    }
  });
}
