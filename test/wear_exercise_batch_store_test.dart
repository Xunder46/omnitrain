// The phone's exercise-list batches as stored records, and the prune that
// keeps only the activated catalog version (plan 312).
//
// Scenario mapping:
//   S-31216a pruneExerciseBatches keeps the named version and touches no other
//            record type
//   S-31216b pruneExerciseBatches with a version that is not stored drops
//            nothing
//   S-31216c a batch row round-trips through the store, exercises json
//            untouched
//   S-31212a recommendedFor survives WatchCatalogExercise json
//
// Plain `test()` throughout. S-31216a..S-31216c run under the in-memory store
// and under Hive in a temp directory: a stored row is read back differently by
// each.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:omnitrain/watch/session/hive_watch_session_store.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_records.dart';
import 'package:omnitrain/watch/session/watch_session_store.dart';
import 'package:omnitrain/watch/start/watch_routine_catalog.dart';

final DateTime _t = DateTime.utc(2026, 1, 5, 10);

const List<String> _ids = ['e1', 'e2', 'e3'];
const List<String> _names = ['Alpha', 'Bravo', 'Charlie'];

List<Map<String, Object?>> _exercises(int from, int count) => [
  for (var i = from; i < from + count; i++)
    {
      'exerciseId': _ids[i],
      'name': _names[i],
      'capabilities': const ['sets', 'reps', 'load'],
    },
];

WatchExerciseBatchRecord _batch(
  String version,
  int index, {
  required int batchCount,
  required int totalCount,
  required int from,
  required int count,
}) => WatchExerciseBatchRecord(
  recordId: WatchExerciseBatchRecord.idFor(version, index),
  recordedAt: _t,
  generatedAt: _t,
  catalogVersion: version,
  batchIndex: index,
  batchCount: batchCount,
  totalCount: totalCount,
  exercises: _exercises(from, count),
);

/// The fixture versions: two batches of `v-a`, one of `v-b`, and one row of
/// another record type the prune must not touch.
Future<void> _seed(WatchSessionStore store) async {
  await store.append(
    _batch('v-a', 0, batchCount: 2, totalCount: 3, from: 0, count: 2),
  );
  await store.append(
    _batch('v-a', 1, batchCount: 2, totalCount: 3, from: 2, count: 1),
  );
  await store.append(
    _batch('v-b', 0, batchCount: 1, totalCount: 2, from: 0, count: 2),
  );
  await store.append(
    WatchRoutineCatalogRecord(
      recordId: 'rc-1',
      recordedAt: _t,
      generatedAt: _t,
    ),
  );
}

void _scenarios(WatchSessionStore Function() newStore) {
  test(
    'S-31216a pruneExerciseBatches keeps the named version and no other record type is touched',
    () async {
      final store = newStore();
      await _seed(store);

      final dropped = await store.pruneExerciseBatches(keepingVersion: 'v-b');
      final contents = await store.readAll();

      expect(
        dropped,
        unorderedEquals(['exb-v-a-0', 'exb-v-a-1']),
        reason:
            'every batch of a version the wrist did not activate is dropped',
      );
      expect(
        [for (final row in contents.exerciseBatches) row.recordId],
        ['exb-v-b-0'],
      );
      expect(contents.exerciseBatches.single.catalogVersion, 'v-b');
      expect(contents.routineCatalogs.map((row) => row.recordId), ['rc-1']);
      expect(contents.isEmpty, isFalse);
      expect(
        await store.pruneExerciseBatches(keepingVersion: 'v-b'),
        isEmpty,
        reason: 'pruning the same version again drops nothing',
      );
    },
  );

  test(
    'S-31216b pruneExerciseBatches with a version that is not stored drops nothing',
    () async {
      final store = newStore();
      await _seed(store);

      final dropped = await store.pruneExerciseBatches(keepingVersion: 'v-zzz');
      final contents = await store.readAll();

      expect(dropped, isEmpty);
      expect([
        for (final row in contents.exerciseBatches) row.recordId,
      ], unorderedEquals(['exb-v-a-0', 'exb-v-a-1', 'exb-v-b-0']));
      expect(contents.routineCatalogs, hasLength(1));
    },
  );

  test(
    'S-31216c a batch row round trips through the store with its exercises json untouched',
    () async {
      final store = newStore();
      await store.append(
        WatchExerciseBatchRecord(
          recordId: WatchExerciseBatchRecord.idFor('v-a', 0),
          recordedAt: _t,
          generatedAt: _t,
          catalogVersion: 'v-a',
          batchIndex: 0,
          batchCount: 1,
          totalCount: 1,
          exercises: [
            {
              'exerciseId': 'e2',
              'name': 'Bravo',
              'capabilities': const ['sets', 'reps', 'load'],
              'recommendedFor': ['resistance_lifting'],
            },
          ],
        ),
      );

      final contents = await store.readAll();

      expect(contents.exerciseBatches, isNotEmpty);
      expect(contents.isEmpty, isFalse);
      final row = contents.exerciseBatches.single;
      expect(row.recordId, 'exb-v-a-0');
      expect(row.catalogVersion, 'v-a');
      expect(row.generatedAt, _t);
      expect(row.batchIndex, 0);
      expect(row.batchCount, 1);
      expect(row.totalCount, 1);
      expect(row.sessionId, isEmpty);
      expect(row.exercises, [
        {
          'exerciseId': 'e2',
          'name': 'Bravo',
          'capabilities': ['sets', 'reps', 'load'],
          'recommendedFor': ['resistance_lifting'],
        },
      ]);
    },
  );
}

void main() {
  group('Mock', () {
    _scenarios(InMemoryWatchSessionStore.new);
  });

  group('Hive', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('wear_exercise_batch_');
      Hive.init(tempDir.path);
    });

    tearDown(() async {
      await Hive.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    _scenarios(HiveWatchSessionStore.new);
  });

  test('S-31212a recommendedFor survives WatchCatalogExercise json', () {
    final withList = WatchCatalogExercise.fromJson({
      'exerciseId': 'e2',
      'name': 'Bravo',
      'capabilities': ['sets', 'reps', 'load'],
      'recommendedFor': ['resistance_lifting'],
    });
    expect(withList.recommendedFor, ['resistance_lifting']);
    expect(
      withList.toJson(),
      containsPair('recommendedFor', ['resistance_lifting']),
    );

    final without = WatchCatalogExercise(
      exerciseId: 'e1',
      name: 'Alpha',
      capabilities: const ['sets', 'reps', 'load'],
    );
    expect(without.recommendedFor, isEmpty);
    expect(without.toJson().containsKey('recommendedFor'), isFalse);

    final mixed = WatchCatalogExercise.fromJson({
      'exerciseId': 'e3',
      'name': 'Charlie',
      'capabilities': ['sets', 'reps', 'load'],
      'recommendedFor': ['resistance_lifting', 7, null],
    });
    expect(mixed.recommendedFor, ['resistance_lifting']);
  });
}
