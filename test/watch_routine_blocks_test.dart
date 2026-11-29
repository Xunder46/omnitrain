// The routine's blocks a watch run gets on the phone: the helper
// `WatchRoutineBlocks.apply` over the seeded store.
//
// Plan: `docs/plans/2026-11-29-346-watch-routine-blocks-plan/`
// `2026-11-29-346-watch-routine-blocks-plan.md`. Scenario mapping:
//   S-34603 three efforts in blocks, one stays loose
//   S-34604 a segment with no effort in the run makes no block
//   S-34605 apply twice makes no doubled block
//   S-34610 the routine's own order decides the blocks, not the stored order
//   S-34602 the wrist's tokened slot ids decode to the same blocks
//   S-34609a the Wear OS wrist's own slot ids through the helper
//   S-34609b the Apple watch names the slots the matcher reads (source guard)
//
// Plain `test()` only, over both stores through `harnessFactories`. Nothing is
// tapped or pumped: the fixture is seeded through the repository, the helper is
// called directly, and the store is read back.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/constants/block_types.dart';
import 'package:omnitrain/core/services/watch_routine_blocks.dart';
import 'package:omnitrain/core/utils/logged_entry_rows.dart';
import 'package:omnitrain/data/models/models.dart';
import 'package:omnitrain/data/repositories/workout_repository.dart';
import 'package:omnitrain/watch/start/watch_routine_catalog.dart';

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

/// A session with one segment and one loose effort per row of [efforts]:
/// effort `n` carries `orderIndex = topLevelOrderIndex = n`, in order.
Future<void> _seedSession(
  WorkoutRepository repository, {
  required String sessionId,
  required List<(String effortId, String exerciseId)> efforts,
}) async {
  await repository.createSession(
    TrainingSession(
      id: sessionId,
      ownerUserId: 'user-346',
      startedAtMs: _atMs,
      endedAtMs: _atMs + 3600000,
      createdAtMs: _atMs,
      updatedAtMs: _atMs,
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
  for (final (effortId, exerciseId) in efforts) {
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

/// The Wear OS wrist's own slot ids for the routine's efforts (D-34609):
/// `WatchRoutineEffort.slotFor` builds `sx-<effortId>~<token>`.
List<WatchSlotEffort> _wearSlots() {
  const routineEfforts = [
    WatchRoutineEffort(
      effortId: 'eff-a',
      exerciseId: 'ex-bench',
      exerciseName: 'Bench Press',
      effortKind: BlockTypes.set,
      capabilities: ['reps', 'sets', 'load'],
    ),
    WatchRoutineEffort(
      effortId: 'eff-b',
      exerciseId: 'ex-squat',
      exerciseName: 'Back Squat',
      effortKind: BlockTypes.set,
      capabilities: ['reps', 'sets', 'load'],
    ),
    WatchRoutineEffort(
      effortId: 'eff-c',
      exerciseId: 'ex-row',
      exerciseName: 'Row',
      effortKind: BlockTypes.set,
      capabilities: ['reps', 'sets', 'load'],
    ),
  ];
  return [
    for (final effort in routineEfforts)
      WatchSlotEffort(
        effortId: 'e-${effort.effortId.substring(4)}',
        slotId: effort.slotFor('tokw')['sessionExerciseId']! as String,
      ),
  ];
}

void main() {
  test(
    'S-34603 apply groups the run into the routine blocks, the rest loose',
    () async {
      for (final factory in harnessFactories) {
        final harness = factory();
        final repository = await harness.open();
        try {
          await _seedRoutine346(repository);
          await _seedSession(
            repository,
            sessionId: 's-346',
            efforts: const [
              ('e-extra', 'ex-bench'),
              ('e-a', 'ex-bench'),
              ('e-b', 'ex-squat'),
              ('e-c', 'ex-row'),
            ],
          );

          final made = await WatchRoutineBlocks(repository).apply(
            sessionId: 's-346',
            templateId: 'tpl-346',
            atMs: _atMs,
            efforts: const [
              WatchSlotEffort(effortId: 'e-extra', slotId: 'sx-gone'),
              WatchSlotEffort(effortId: 'e-a', slotId: 'sx-eff-a'),
              WatchSlotEffort(effortId: 'e-b', slotId: 'sx-eff-b'),
              WatchSlotEffort(effortId: 'e-c', slotId: 'sx-eff-c'),
            ],
          );

          expect(
            made,
            2,
            reason: '${harness.name}: one block per named segment',
          );
          final blocks = await _blocks(repository, 's-346');
          expect(blocks, hasLength(2), reason: harness.name);
          expect(blocks[0].name, 'Push');
          expect(blocks[1].name, 'Block 2');
          expect(blocks[0].orderIndex, 0);
          expect(blocks[1].orderIndex, 1);
          expect(blocks[0].topLevelOrderIndex, 0);
          expect(blocks[1].topLevelOrderIndex, 1);

          final efforts = await _effortsOf(repository, 's-346');
          final a = efforts['e-a']!;
          final b = efforts['e-b']!;
          final c = efforts['e-c']!;
          final extra = efforts['e-extra']!;
          expect(a.blockId, blocks[0].id, reason: harness.name);
          expect(b.blockId, blocks[0].id, reason: harness.name);
          expect(a.blockOrderIndex, 0, reason: harness.name);
          expect(b.blockOrderIndex, 1, reason: harness.name);
          expect(c.blockId, blocks[1].id, reason: harness.name);
          expect(
            extra.blockId,
            isNull,
            reason: '${harness.name}: sx-gone names no routine effort',
          );
          expect(extra.topLevelOrderIndex, 2, reason: harness.name);
          expect(extra.orderIndex, 2, reason: harness.name);
        } finally {
          await harness.close();
        }
      }
    },
  );

  test('S-34604 a segment with no effort in the run makes no block', () async {
    for (final factory in harnessFactories) {
      final harness = factory();
      final repository = await harness.open();
      try {
        await _seedRoutine346(repository);

        // (a) Only the unnamed segment's effort: one block, `Block 1`.
        await _seedSession(
          repository,
          sessionId: 's-34604a',
          efforts: const [('e-c', 'ex-row')],
        );
        expect(
          await WatchRoutineBlocks(repository).apply(
            sessionId: 's-34604a',
            templateId: 'tpl-346',
            atMs: _atMs,
            efforts: const [
              WatchSlotEffort(effortId: 'e-c', slotId: 'sx-eff-c'),
            ],
          ),
          1,
          reason: harness.name,
        );
        var blocks = await _blocks(repository, 's-34604a');
        expect(blocks, hasLength(1), reason: harness.name);
        expect(blocks.single.name, 'Block 1', reason: harness.name);
        expect(
          (await _effortsOf(repository, 's-34604a'))['e-c']!.blockId,
          blocks.single.id,
          reason: harness.name,
        );

        // (b) Only the named segment's first effort: `Push`; the unnamed
        // segment made no block.
        await _seedSession(
          repository,
          sessionId: 's-34604b',
          efforts: const [('e-a', 'ex-bench')],
        );
        expect(
          await WatchRoutineBlocks(repository).apply(
            sessionId: 's-34604b',
            templateId: 'tpl-346',
            atMs: _atMs,
            efforts: const [
              WatchSlotEffort(effortId: 'e-a', slotId: 'sx-eff-a'),
            ],
          ),
          1,
          reason: harness.name,
        );
        blocks = await _blocks(repository, 's-34604b');
        expect(blocks, hasLength(1), reason: harness.name);
        expect(blocks.single.name, 'Push', reason: harness.name);

        // Nothing to place: no block and no throw.
        await _seedSession(
          repository,
          sessionId: 's-34604e',
          efforts: const [],
        );
        expect(
          await WatchRoutineBlocks(repository).apply(
            sessionId: 's-34604e',
            templateId: 'tpl-346',
            atMs: _atMs,
            efforts: const [],
          ),
          0,
          reason: harness.name,
        );
        expect(await _blocks(repository, 's-34604e'), isEmpty);

        // A slot id without the `sx-` prefix names nothing: no block.
        await _seedSession(
          repository,
          sessionId: 's-34604p',
          efforts: const [('e-a', 'ex-bench')],
        );
        expect(
          await WatchRoutineBlocks(repository).apply(
            sessionId: 's-34604p',
            templateId: 'tpl-346',
            atMs: _atMs,
            efforts: const [WatchSlotEffort(effortId: 'e-a', slotId: 'eff-a')],
          ),
          0,
          reason: harness.name,
        );
        expect(await _blocks(repository, 's-34604p'), isEmpty);
      } finally {
        await harness.close();
      }
    }
  });

  test('S-34610 the routine\'s own order decides the blocks, not the order its '
      'rows were stored in', () async {
    for (final factory in harnessFactories) {
      final harness = factory();
      final repository = await harness.open();
      try {
        await repository.createTemplate(
          WorkoutTemplate(
            id: 'tpl-346',
            name: 'Push and Pull',
            createdAtMs: _atMs,
            updatedAtMs: _atMs,
          ),
        );
        // Stored back to front: the second segment first, `eff-b` before
        // `eff-a`.
        for (final (id, order, name) in const [
          ('seg-346-1', 1, null),
          ('seg-346-0', 0, 'Push'),
        ]) {
          await repository.createTemplateSegment(
            TemplateSegment(
              id: id,
              templateId: 'tpl-346',
              orderIndex: order,
              segmentType: BlockTypes.strengthSets,
              name: name,
              createdAtMs: _atMs,
              updatedAtMs: _atMs,
            ),
          );
        }
        for (final (id, segmentId, order, exerciseId) in const [
          ('eff-c', 'seg-346-1', 0, 'ex-row'),
          ('eff-b', 'seg-346-0', 1, 'ex-squat'),
          ('eff-a', 'seg-346-0', 0, 'ex-bench'),
        ]) {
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
        await _seedSession(
          repository,
          sessionId: 's-346',
          efforts: const [
            ('e-c', 'ex-row'),
            ('e-b', 'ex-squat'),
            ('e-a', 'ex-bench'),
          ],
        );

        await WatchRoutineBlocks(repository).apply(
          sessionId: 's-346',
          templateId: 'tpl-346',
          atMs: _atMs,
          efforts: const [
            WatchSlotEffort(effortId: 'e-c', slotId: 'sx-eff-c'),
            WatchSlotEffort(effortId: 'e-b', slotId: 'sx-eff-b'),
            WatchSlotEffort(effortId: 'e-a', slotId: 'sx-eff-a'),
          ],
        );

        final blocks = await _blocks(repository, 's-346');
        expect(
          blocks.map((block) => block.name).toList(),
          ['Push', 'Block 2'],
          reason: '${harness.name}: the routine\'s first segment is first',
        );
        final efforts = await _effortsOf(repository, 's-346');
        expect(efforts['e-a']!.blockId, blocks[0].id);
        expect(efforts['e-b']!.blockId, blocks[0].id);
        expect(efforts['e-c']!.blockId, blocks[1].id);
        expect(
          efforts['e-a']!.blockOrderIndex,
          lessThan(efforts['e-b']!.blockOrderIndex!),
          reason: '${harness.name}: eff-a comes before eff-b in the routine',
        );
      } finally {
        await harness.close();
      }
    }
  });

  test('S-34605 apply twice makes no doubled block', () async {
    for (final factory in harnessFactories) {
      final harness = factory();
      final repository = await harness.open();
      try {
        await _seedRoutine346(repository);
        await _seedSession(
          repository,
          sessionId: 's-346',
          efforts: const [
            ('e-extra', 'ex-bench'),
            ('e-a', 'ex-bench'),
            ('e-b', 'ex-squat'),
            ('e-c', 'ex-row'),
          ],
        );
        const fixture = [
          WatchSlotEffort(effortId: 'e-extra', slotId: 'sx-gone'),
          WatchSlotEffort(effortId: 'e-a', slotId: 'sx-eff-a'),
          WatchSlotEffort(effortId: 'e-b', slotId: 'sx-eff-b'),
          WatchSlotEffort(effortId: 'e-c', slotId: 'sx-eff-c'),
        ];

        expect(
          await WatchRoutineBlocks(repository).apply(
            sessionId: 's-346',
            templateId: 'tpl-346',
            atMs: _atMs,
            efforts: fixture,
          ),
          2,
          reason: harness.name,
        );
        final blocks = await _blocks(repository, 's-346');
        final effortBlockIds = {
          for (final entry in (await _effortsOf(repository, 's-346')).entries)
            entry.key: entry.value.blockId,
        };

        expect(
          await WatchRoutineBlocks(repository).apply(
            sessionId: 's-346',
            templateId: 'tpl-346',
            atMs: _atMs,
            efforts: fixture,
          ),
          0,
          reason: '${harness.name}: the blocks are already there',
        );
        expect(
          [for (final block in await _blocks(repository, 's-346')) block.id],
          [for (final block in blocks) block.id],
          reason: harness.name,
        );
        expect(
          {
            for (final entry in (await _effortsOf(repository, 's-346')).entries)
              entry.key: entry.value.blockId,
          },
          effortBlockIds,
          reason: harness.name,
        );
      } finally {
        await harness.close();
      }
    }
  });

  test(
    'S-34602 the wrist tokened slot ids decode to the same blocks',
    () async {
      for (final factory in harnessFactories) {
        final harness = factory();
        final repository = await harness.open();
        try {
          await _seedRoutine346(repository);
          await _seedSession(
            repository,
            sessionId: 's-346',
            efforts: const [
              ('e-a', 'ex-bench'),
              ('e-b', 'ex-squat'),
              ('e-c', 'ex-row'),
            ],
          );

          expect(
            await WatchRoutineBlocks(repository).apply(
              sessionId: 's-346',
              templateId: 'tpl-346',
              atMs: _atMs,
              efforts: const [
                WatchSlotEffort(effortId: 'e-a', slotId: 'sx-eff-a~9f3'),
                WatchSlotEffort(effortId: 'e-b', slotId: 'sx-eff-b~9f3'),
                WatchSlotEffort(effortId: 'e-c', slotId: 'sx-eff-c~9f3'),
              ],
            ),
            2,
            reason: harness.name,
          );

          final blocks = await _blocks(repository, 's-346');
          expect(blocks, hasLength(2), reason: harness.name);
          expect([for (final block in blocks) block.name], ['Push', 'Block 2']);
          final efforts = await _effortsOf(repository, 's-346');
          expect(efforts['e-a']!.blockId, blocks[0].id, reason: harness.name);
          expect(efforts['e-b']!.blockId, blocks[0].id, reason: harness.name);
          expect(efforts['e-c']!.blockId, blocks[1].id, reason: harness.name);
        } finally {
          await harness.close();
        }
      }
    },
  );

  test('S-34609a the Wear wrist own slot ids go through the helper', () async {
    for (final factory in harnessFactories) {
      final harness = factory();
      final repository = await harness.open();
      try {
        await _seedRoutine346(repository);
        await _seedSession(
          repository,
          sessionId: 's-346',
          efforts: const [
            ('e-a', 'ex-bench'),
            ('e-b', 'ex-squat'),
            ('e-c', 'ex-row'),
          ],
        );
        final slots = _wearSlots();
        expect(
          [for (final slot in slots) slot.slotId],
          ['sx-eff-a~tokw', 'sx-eff-b~tokw', 'sx-eff-c~tokw'],
          reason: 'the Wear form is the same id the Apple watch sends',
        );

        expect(
          await WatchRoutineBlocks(repository).apply(
            sessionId: 's-346',
            templateId: 'tpl-346',
            atMs: _atMs,
            efforts: slots,
          ),
          2,
          reason: harness.name,
        );

        final blocks = await _blocks(repository, 's-346');
        expect(blocks, hasLength(2), reason: harness.name);
        expect([for (final block in blocks) block.name], ['Push', 'Block 2']);
        final efforts = await _effortsOf(repository, 's-346');
        expect(efforts['e-a']!.blockId, blocks[0].id, reason: harness.name);
        expect(efforts['e-b']!.blockId, blocks[0].id, reason: harness.name);
        expect(efforts['e-c']!.blockId, blocks[1].id, reason: harness.name);
      } finally {
        await harness.close();
      }
    }
  });

  test('S-34609b the Apple watch names the slots the matcher reads', () {
    final source = File(
      'watch/watchos/Sources/WatchSessionEngine/WatchRoutineRecords.swift',
    ).readAsStringSync();
    expect(
      source,
      contains(r'sessionExerciseId: "sx-\(effortId)~\(token)"'),
      reason:
          'if the Apple watch slot id changes, WatchRoutineMatcher.effortIdOf '
          'and the block builder stop matching',
    );
  });
}
