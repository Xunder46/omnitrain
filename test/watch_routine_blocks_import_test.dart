// The importer gives a wrist run its routine's blocks when it creates the
// session — and never after, and never on the paths that must not.
//
// Plan: `docs/plans/2026-11-29-346-watch-routine-blocks-plan/`
// `2026-11-29-346-watch-routine-blocks-plan.md`. Scenario mapping:
//   S-34601 a routine run imports with the routine's blocks
//   S-34607 a later pass never rewrites a blocked effort's place
//   S-34608a a free run imports with no blocks
//   S-34608b a session the phone already holds gains no block
//   S-34609c the Wear OS wrist's own slot ids through the importer
//
// The staging helpers are copied from `test/watch_routine_link_import_test.dart`
// (S-12515's fixture style), typed on `WorkoutRepository` so both stores run:
// every stored scenario goes through `harnessFactories` with plain `test()`.

import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/constants/block_types.dart';
import 'package:omnitrain/core/services/watch_session_importer.dart';
import 'package:omnitrain/core/utils/logged_entry_rows.dart';
import 'package:omnitrain/data/models/models.dart';
import 'package:omnitrain/data/repositories/workout_repository.dart';
import 'package:omnitrain/state/watch/watch_session_inbox.dart';
import 'package:omnitrain/watch/start/watch_routine_catalog.dart';

import 'helpers/repository_harness.dart' show harnessFactories;
import 'helpers/watch_capture_import_harness.dart'
    show CaptureTransport, observationsUp, seedExercise;

/// The phone's clock: fixed, so every stamp the inbox writes is the same.
final DateTime _phoneNow = DateTime.utc(2026, 11, 5, 11);

const int _atMs = 1730000000000;

const String _startIso = '2026-11-05T10:10:00Z';
const String _endIso = '2026-11-05T10:40:00Z';

/// A set the wrist logged earlier than every other row (S-34607's late entry).
const String _earlyIso = '2026-11-05T10:15:00Z';

/// The run's slots: the routine's effort id under the wrist's `sx-` form.
const Map<String, String> _slots346 = {
  'sx-eff-a': 'ex-bench',
  'sx-eff-b': 'ex-squat',
  'sx-eff-c': 'ex-row',
};

int _msOf(String iso) => DateTime.parse(iso).toUtc().millisecondsSinceEpoch;

WatchSessionInbox _inbox(WorkoutRepository repository) {
  var ids = 0;
  return WatchSessionInbox(
    repository: repository,
    transport: CaptureTransport(),
    clock: () => _phoneNow,
    idFactory: () => 'msg-phone-${++ids}',
    onHistoryChanged: () async {},
    // A failure inside the inbox fails the test where it happened.
    onFailure: Error.throwWithStackTrace,
  );
}

Map<String, Object?> _set(
  String entryId, {
  required String slot,
  required String exerciseId,
  String loggedAt = '2026-11-05T10:20:00Z',
}) => {
  'entryId': entryId,
  'eventId': entryId,
  'kind': 'set',
  'loggedAt': loggedAt,
  'sessionExerciseId': slot,
  'exerciseId': exerciseId,
  'reps': 8,
  'loadKg': 40,
};

Map<String, Object?> _end(String sessionId) => {
  'entryId': 'end-$sessionId',
  'eventId': 'end-$sessionId',
  'kind': 'session_end',
  'loggedAt': _endIso,
  'startedAt': _startIso,
  'endedAt': _endIso,
  'status': 'completed',
};

/// One set row per slot, then the completed end: the pass that imports a
/// finished session.
Future<void> _stageRun(
  WorkoutRepository repository,
  String sessionId,
  Map<String, String> slots,
) async {
  final inbox = _inbox(repository);
  final entries = slots.keys.toList();
  for (var i = 0; i < entries.length; i++) {
    await inbox.receive(
      observationsUp(sessionId, [
        _set('entry-$i', slot: entries[i], exerciseId: slots[entries[i]]!),
      ], messageId: 'msg-$i'),
    );
  }
  await inbox.receive(
    observationsUp(sessionId, [_end(sessionId)], messageId: 'msg-end'),
  );
}

void main() {
  test(
    'S-34601 a routine run the watch brings imports with its blocks',
    () async {
      for (final factory in harnessFactories) {
        final harness = factory();
        final repository = await harness.open();
        try {
          await _seedCatalog(repository);
          await _seedRoutine346(repository);
          await _stageRun(repository, 'w-346', _slots346);

          final session = await repository.getSession('w-346');
          expect(session, isNotNull);
          expect(
            session!.routineTemplateId,
            'tpl-346',
            reason: '${harness.name}: the run is the routine',
          );

          final blocks = [...await repository.getSessionBlocks('w-346')]
            ..sort((a, b) => a.orderIndex.compareTo(b.orderIndex));
          expect(
            [for (final block in blocks) block.name],
            ['Push', 'Block 2'],
            reason: harness.name,
          );

          final efforts = await _effortsOf(repository, 'w-346');
          final bench = _byExercise(efforts, 'ex-bench');
          final squat = _byExercise(efforts, 'ex-squat');
          final row = _byExercise(efforts, 'ex-row');
          expect(bench.blockId, blocks[0].id, reason: harness.name);
          expect(squat.blockId, blocks[0].id, reason: harness.name);
          expect(
            bench.blockOrderIndex!,
            lessThan(squat.blockOrderIndex!),
            reason: '${harness.name}: bench before squat inside Push',
          );
          expect(row.blockId, blocks[1].id, reason: harness.name);
          expect(
            [for (final effort in efforts) effort.blockId],
            everyElement(isNotNull),
            reason: '${harness.name}: no effort the routine claims stays loose',
          );
        } finally {
          await harness.close();
        }
      }
    },
  );

  test('S-34607 a later pass never rewrites a blocked effort place', () async {
    for (final factory in harnessFactories) {
      final harness = factory();
      final repository = await harness.open();
      try {
        await _seedCatalog(repository);
        await _seedRoutine346(repository);
        await _stageRun(repository, 'w-346', _slots346);

        final placesBefore = await _blockedPlaces(repository, 'w-346');
        final blocksBefore = [...await repository.getSessionBlocks('w-346')];

        // A late entry of `eff-c`, logged earlier than every other row, makes
        // the ranks change on the next pass.
        final inbox = _inbox(repository);
        await inbox.receive(
          observationsUp('w-346', [
            _set(
              'entry-late-c',
              slot: 'sx-eff-c',
              exerciseId: 'ex-row',
              loggedAt: _earlyIso,
            ),
          ], messageId: 'msg-late'),
        );

        final blocksAfter = [...await repository.getSessionBlocks('w-346')];
        expect(
          [for (final block in blocksAfter) block.id],
          [for (final block in blocksBefore) block.id],
          reason: harness.name,
        );
        expect(
          [for (final block in blocksAfter) block.name],
          [for (final block in blocksBefore) block.name],
          reason: harness.name,
        );
        expect(
          await _blockedPlaces(repository, 'w-346'),
          placesBefore,
          reason:
              '${harness.name}: the blocked efforts keep the place the first '
              'pass gave them',
        );
      } finally {
        await harness.close();
      }
    }
  });

  test('S-34608a a free run the watch brings imports with no blocks', () async {
    for (final factory in harnessFactories) {
      final harness = factory();
      final repository = await harness.open();
      try {
        await _seedCatalog(repository);
        await _seedRoutine346(repository);
        await _stageRun(repository, 'w-346', {'sx-ex-bench': 'ex-bench'});

        final session = await repository.getSession('w-346');
        expect(session, isNotNull);
        expect(
          session!.routineTemplateId,
          isNull,
          reason: '${harness.name}: the run is free',
        );
        expect(
          await repository.getSessionBlocks('w-346'),
          isEmpty,
          reason: harness.name,
        );
      } finally {
        await harness.close();
      }
    }
  });

  test('S-34608b a session the phone already holds gains no block', () async {
    for (final factory in harnessFactories) {
      final harness = factory();
      final repository = await harness.open();
      try {
        await _seedCatalog(repository);
        await _seedRoutine346(repository);

        // The phone's own session: one effort the wrist writes into, no block.
        final segmentId = WatchSessionImporter.segmentIdFor('w-346');
        await repository.createSession(
          TrainingSession(
            id: 'w-346',
            ownerUserId: LoggedEntryRows.ownerUserId,
            startedAtMs: _msOf(_startIso),
            endedAtMs: _msOf(_endIso),
            createdAtMs: _msOf(_startIso),
            updatedAtMs: _msOf(_endIso),
          ),
        );
        await repository.createSegment(
          LoggedEntryRows.defaultSegment(
            id: segmentId,
            sessionId: 'w-346',
            atMs: _msOf(_startIso),
          ),
        );
        await repository.createEffort(
          SegmentEffort(
            id: 'sx-eff-a',
            segmentId: segmentId,
            orderIndex: 0,
            topLevelOrderIndex: 0,
            effortKind: BlockTypes.set,
            exerciseId: 'ex-bench',
            createdAtMs: _msOf(_startIso),
            updatedAtMs: _msOf(_startIso),
          ),
        );
        await _stageRowsForMerge(repository, 'w-346', _slots346);

        await WatchSessionImporter(
          repository: repository,
          clock: () => _phoneNow,
        ).apply('w-346', phoneOwnsSession: true);

        expect(
          await repository.getSessionBlocks('w-346'),
          isEmpty,
          reason: '${harness.name}: a merge never builds a block',
        );
      } finally {
        await harness.close();
      }
    }
  });

  test('S-34609c the Wear wrist own slot ids through the importer', () async {
    for (final factory in harnessFactories) {
      final harness = factory();
      final repository = await harness.open();
      try {
        await _seedCatalog(repository);
        await _seedRoutine346(repository);
        const routineEfforts = [
          ('eff-a', 'ex-bench'),
          ('eff-b', 'ex-squat'),
          ('eff-c', 'ex-row'),
        ];
        final slots = {
          for (final (effortId, exerciseId) in routineEfforts)
            WatchRoutineEffort(
                      effortId: effortId,
                      exerciseId: exerciseId,
                      exerciseName: exerciseId,
                      effortKind: BlockTypes.set,
                      capabilities: const ['reps', 'sets', 'load'],
                    ).slotFor('tokw')['sessionExerciseId']!
                    as String:
                exerciseId,
        };

        await _stageRun(repository, 'w-346', slots);

        final session = await repository.getSession('w-346');
        expect(session!.routineTemplateId, 'tpl-346', reason: harness.name);
        final blocks = [...await repository.getSessionBlocks('w-346')]
          ..sort((a, b) => a.orderIndex.compareTo(b.orderIndex));
        expect(
          [for (final block in blocks) block.name],
          ['Push', 'Block 2'],
          reason: harness.name,
        );
        final efforts = await _effortsOf(repository, 'w-346');
        final bench = _byExercise(efforts, 'ex-bench');
        final squat = _byExercise(efforts, 'ex-squat');
        final row = _byExercise(efforts, 'ex-row');
        expect(bench.blockId, blocks[0].id, reason: harness.name);
        expect(squat.blockId, blocks[0].id, reason: harness.name);
        expect(row.blockId, blocks[1].id, reason: harness.name);
      } finally {
        await harness.close();
      }
    }
  });
}

/// The catalog the run names.
Future<void> _seedCatalog(WorkoutRepository repository) async {
  const exercises = [
    ('ex-bench', 'Bench Press'),
    ('ex-squat', 'Back Squat'),
    ('ex-row', 'Row'),
  ];
  for (final (id, name) in exercises) {
    await seedExercise(
      repository,
      id: id,
      name: name,
      capabilities: const ['reps', 'sets', 'load'],
    );
  }
}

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

/// The wrist rows staged directly into the store, the way a merge reads them —
/// the caller runs `WatchSessionImporter.apply(..., phoneOwnsSession: true)`
/// itself, so the inbox must not settle the session first.
Future<void> _stageRowsForMerge(
  WorkoutRepository repository,
  String sessionId,
  Map<String, String> slots,
) async {
  var receivedAt = _msOf(_startIso);
  final entries = slots.keys.toList();
  for (var i = 0; i < entries.length; i++) {
    await repository.stageWatchInboxEntry(
      WatchInboxEntry(
        entryId: 'entry-$i',
        watchSessionId: sessionId,
        kind: WatchInboxEntry.kindSet,
        origin: WatchInboxEntry.originWatch,
        payload: _set(
          'entry-$i',
          slot: entries[i],
          exerciseId: slots[entries[i]]!,
        ),
        receivedAtMs: receivedAt,
      ),
    );
    receivedAt += 1000;
  }
  await repository.stageWatchInboxEntry(
    WatchInboxEntry(
      entryId: 'end-$sessionId',
      watchSessionId: sessionId,
      kind: WatchInboxEntry.kindSessionEnd,
      origin: WatchInboxEntry.originWatch,
      payload: _end(sessionId),
      receivedAtMs: receivedAt,
    ),
  );
}

/// The efforts of the session, every segment.
Future<List<SegmentEffort>> _effortsOf(
  WorkoutRepository repository,
  String sessionId,
) async {
  final efforts = <SegmentEffort>[];
  for (final segment in await repository.getSessionSegments(sessionId)) {
    efforts.addAll(await repository.getSegmentEfforts(segment.id));
  }
  return efforts;
}

SegmentEffort _byExercise(List<SegmentEffort> efforts, String exerciseId) =>
    efforts.singleWhere((effort) => effort.exerciseId == exerciseId);

/// Every blocked effort's place, keyed by effort id.
Future<Map<String, (String?, int, int, int?)>> _blockedPlaces(
  WorkoutRepository repository,
  String sessionId,
) async => {
  for (final effort in await _effortsOf(repository, sessionId))
    effort.id: (
      effort.blockId,
      effort.orderIndex,
      effort.topLevelOrderIndex ?? effort.orderIndex,
      effort.blockOrderIndex,
    ),
};
