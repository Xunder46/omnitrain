// The apply rules for `exercises_down` batches, and what a relaunch restores
// from them (plan 312, D-31204 and D-31205).
//
// Scenario mapping:
//   S-31201 a version activates once every batch of it has arrived
//   S-31202 activation does not depend on arrival order; the list is assembled
//           in batchIndex order
//   S-31203 applying the same batch twice stores one row
//   S-31204 a newer complete version replaces the active one and prunes the
//           old rows
//   S-31205 a half version does not replace the active list until its last
//           batch arrives
//   S-31206 a version older than the active list is dropped, nothing stored
//   S-31207 a batch whose counts disagree with the stored rows is refused
//   S-31208 what restore() rebuilds: the active version over a half one, the
//           greatest generatedAt among complete versions, the append sequence
//           as the tie-break, and nothing when only a half version is stored
//           (S-31208a carries S-31212's relaunch half)
//   S-31209 two batches of one version interleave at the awaits: the
//           re-read after the append still activates the version
//   S-31210 a half batch of an older version completes after a newer version
//           activated: the newer one stands
//
// Plain `test()` throughout. Every scenario runs under the in-memory store and
// under Hive in a temp directory; the interleaving ones run through a store
// that can hold one append in flight.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:omnitrain/core/sync_protocol/message_validator.dart';
import 'package:omnitrain/watch/session/hive_watch_session_store.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_records.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/session/watch_session_store.dart';
import 'package:omnitrain/watch/start/watch_routine_catalog.dart';
import 'package:omnitrain/watch/start/watch_session_start_paths.dart';

const String _protocolRoot = 'watch/sync_protocol';

/// The fixture times (plan 312): the whole list `v-a` was generated at G1, the
/// newer `v-b` and the half `v-d` at G2.
final DateTime _g1 = DateTime.utc(2026, 1, 5, 10);
final DateTime _g2 = DateTime.utc(2026, 1, 5, 10, 5);
final DateTime _g3 = DateTime.utc(2026, 1, 5, 10, 10);

/// Deterministic clock: nothing asserted here reads `DateTime.now()`.
class _Clock {
  _Clock(this.now);

  DateTime now;

  DateTime call() => now;
}

/// The shared schemas, keyed the way `$ref` addresses them.
SyncProtocolValidator _validator() {
  final root = Directory('${Directory.current.path}/$_protocolRoot/schemas');
  return SyncProtocolValidator({
    for (final file in root.listSync(recursive: true).whereType<File>())
      if (file.path.endsWith('.json'))
        file.path.substring(root.path.length + 1).replaceAll(r'\', '/'): jsonDecode(
          file.readAsStringSync(),
        ),
  });
}

Map<String, Object?> _exercise(String id) {
  const names = <String, String>{
    'e1': 'Alpha',
    'e2': 'Bravo',
    'e3': 'Charlie',
    'e4': 'Delta',
    'e5': 'Echo',
  };
  return <String, Object?>{
    'exerciseId': id,
    'name': names[id]!,
    'capabilities': const ['sets', 'reps', 'load'],
    if (id == 'e2') 'recommendedFor': const ['resistance_lifting'],
  };
}

Map<String, Object?> _batchEnvelope({
  required String version,
  required int index,
  required int batchCount,
  required int totalCount,
  required DateTime generatedAt,
  required List<Map<String, Object?>> exercises,
  String? messageId,
}) => <String, Object?>{
  'protocolVersion': 1,
  'messageId': messageId ?? 'msg-exercises-$version-$index',
  'type': 'exercises_down',
  'origin': 'phone',
  'sentAt': utcIso(generatedAt),
  'payload': <String, Object?>{
    'generatedAt': utcIso(generatedAt),
    'catalogVersion': version,
    'batchIndex': index,
    'batchCount': batchCount,
    'totalCount': totalCount,
    'exercises': exercises,
  },
};

/// `v-a`: two batches totalling `[e1, e2, e3]`, generated at [at].
Map<String, Object?> _vaBatch(int index, DateTime at) => _batchEnvelope(
  version: 'v-a',
  index: index,
  batchCount: 2,
  totalCount: 3,
  generatedAt: at,
  exercises: index == 0
      ? [_exercise('e1'), _exercise('e2')]
      : [_exercise('e3')],
);

/// `v-b`: one batch `[e4, e5]`, generated at [at] (the tests use G2).
Map<String, Object?> _vbBatch(DateTime at) => _batchEnvelope(
  version: 'v-b',
  index: 0,
  batchCount: 1,
  totalCount: 2,
  generatedAt: at,
  exercises: [_exercise('e4'), _exercise('e5')],
);

/// `v-d`: two batches totalling `[e4, e5, e3]`, generated at G2.
Map<String, Object?> _vdBatch(int index) => _batchEnvelope(
  version: 'v-d',
  index: index,
  batchCount: 2,
  totalCount: 3,
  generatedAt: _g2,
  exercises: index == 0
      ? [_exercise('e4'), _exercise('e5')]
      : [_exercise('e3')],
);

/// `v-c`: one batch `[e5]`, generated at G1 — older than an active `v-a`.
Map<String, Object?> _vcBatch() => _batchEnvelope(
  version: 'v-c',
  index: 0,
  batchCount: 1,
  totalCount: 1,
  generatedAt: _g1,
  exercises: [_exercise('e5')],
);

/// A batch row appended directly, for the restore scenarios.
WatchExerciseBatchRecord _row({
  required String version,
  required int index,
  required int batchCount,
  required int totalCount,
  required DateTime generatedAt,
  required List<Map<String, Object?>> exercises,
}) => WatchExerciseBatchRecord(
  recordId: WatchExerciseBatchRecord.idFor(version, index),
  recordedAt: generatedAt,
  generatedAt: generatedAt,
  catalogVersion: version,
  batchIndex: index,
  batchCount: batchCount,
  totalCount: totalCount,
  exercises: exercises,
);

/// The complete stored form of one fixture version: `v-a` is two rows, every
/// other version one.
Future<void> _appendVersion(
  WatchSessionStore store,
  String version,
  DateTime at,
) async {
  if (version == 'v-a') {
    await store.append(
      _row(
        version: version,
        index: 0,
        batchCount: 2,
        totalCount: 3,
        generatedAt: at,
        exercises: [_exercise('e1'), _exercise('e2')],
      ),
    );
    await store.append(
      _row(
        version: version,
        index: 1,
        batchCount: 2,
        totalCount: 3,
        generatedAt: at,
        exercises: [_exercise('e3')],
      ),
    );
  } else {
    await store.append(
      _row(
        version: version,
        index: 0,
        batchCount: 1,
        totalCount: 2,
        generatedAt: at,
        exercises: [_exercise('e4'), _exercise('e5')],
      ),
    );
  }
}

List<String> _ids(List<WatchCatalogExercise> exercises) => [
  for (final exercise in exercises) exercise.exerciseId,
];

class _Harness {
  _Harness({required this.store}) : clock = _Clock(_g1);

  final _Clock clock;
  final WatchSessionStore store;
  final List<Map<String, Object?>> emitted = [];
  int _ids = 0;

  WatchSessionEngine newEngine() => WatchSessionEngine(
    store,
    onEmit: emitted.add,
    validator: _validator(),
    clock: clock.call,
    idFactory: () => 'rec-${++_ids}',
    sessionIdFactory: () => 's-watch-1',
  );

  WatchSessionStartPaths newPaths(WatchSessionEngine engine) =>
      WatchSessionStartPaths(
        engine: engine,
        store: store,
        validator: _validator(),
        clock: clock.call,
        idFactory: () => 'cat-${++_ids}',
      );

  /// A fresh paths over the same storage — a relaunch, not a hand-over.
  WatchSessionStartPaths relaunch() => newPaths(newEngine());
}

/// A store that forwards everything to an inner one and can hold ONE append in
/// flight, keyed by record id — two batches of one version interleaving at the
/// awaits (plan 312, S-31209 and S-31210).
class _GatedStore implements WatchSessionStore {
  _GatedStore(this._inner);

  final WatchSessionStore _inner;
  String? _gatedId;
  Completer<void>? _waiting;

  /// Arms the gate: the next [append] of a record with this id suspends.
  void gate(String recordId) => _gatedId = recordId;

  bool get gated => _waiting != null;

  void release() {
    final waiting = _waiting;
    _waiting = null;
    if (waiting != null && !waiting.isCompleted) waiting.complete();
  }

  @override
  Future<T> append<T extends WatchRecord>(T record) async {
    if (record.recordId == _gatedId) {
      _gatedId = null;
      final waiting = Completer<void>();
      _waiting = waiting;
      await waiting.future;
    }
    return _inner.append(record);
  }

  @override
  Future<WatchStoreContents> readAll() => _inner.readAll();

  @override
  Future<List<String>> pruneConfirmed() => _inner.pruneConfirmed();

  @override
  Future<List<String>> pruneSensorSamples(Iterable<String> sessionIds) =>
      _inner.pruneSensorSamples(sessionIds);

  @override
  Future<List<String>> pruneSettledSessions({required int keepingNewest}) =>
      _inner.pruneSettledSessions(keepingNewest: keepingNewest);

  @override
  Future<List<String>> pruneBests({required String keepingRecordId}) =>
      _inner.pruneBests(keepingRecordId: keepingRecordId);

  @override
  Future<List<String>> pruneWater({required String keepingRecordId}) =>
      _inner.pruneWater(keepingRecordId: keepingRecordId);

  @override
  Future<List<String>> pruneWaterTaps({required DateTime loggedBefore}) =>
      _inner.pruneWaterTaps(loggedBefore: loggedBefore);

  @override
  Future<List<String>> pruneExerciseBatches({required String keepingVersion}) =>
      _inner.pruneExerciseBatches(keepingVersion: keepingVersion);
}

/// Bounded pump: turns the event loop until [condition] holds, never hanging.
/// Mock reaches the gate within a couple of turns; Hive's `readAll` opens one
/// box per record family with real file I/O first, so the bound has to cover
/// that warm-up.
Future<void> _pumpUntil(bool Function() condition) async {
  const limit = 500;
  var pumps = 0;
  while (!condition() && pumps < limit) {
    pumps++;
    await Future<void>.delayed(Duration.zero);
  }
  expect(
    condition(),
    isTrue,
    reason: 'the gated append never suspended within $limit event-loop turns',
  );
}

void _scenarios(WatchSessionStore Function({String? name}) newStore) {
  test(
    'S-31201 a version activates once every batch of it has arrived',
    () async {
      final harness = _Harness(store: newStore());
      final paths = harness.newPaths(harness.newEngine());

      expect(
        SyncProtocolValidator.evaluateOrAccept(
          _validator(),
          _vaBatch(0, _g1),
        ).accepted,
        isTrue,
        reason: 'the fixture envelope must pass the real validator',
      );

      final first = await paths.applyExercisesDown(_vaBatch(0, _g1));
      expect(first.decision.accepted, isTrue);
      expect(first.stored, isTrue);
      expect(first.activated, isFalse);
      expect(paths.exercisesVersion, isNull);
      expect(paths.fallbackExercises, isEmpty);

      final second = await paths.applyExercisesDown(_vaBatch(1, _g1));
      expect(second.stored, isTrue);
      expect(second.activated, isTrue);
      expect(paths.exercisesVersion, 'v-a');
      expect(_ids(paths.fallbackExercises), ['e1', 'e2', 'e3']);
    },
  );

  test(
    'S-31202 activation does not depend on arrival order and the list is assembled in batchIndex order',
    () async {
      final harness = _Harness(store: newStore());
      final paths = harness.newPaths(harness.newEngine());

      final first = await paths.applyExercisesDown(_vaBatch(1, _g1));
      expect(first.stored, isTrue);
      expect(first.activated, isFalse);

      final second = await paths.applyExercisesDown(_vaBatch(0, _g1));
      expect(second.activated, isTrue);
      expect(paths.exercisesVersion, 'v-a');
      expect(_ids(paths.fallbackExercises), ['e1', 'e2', 'e3']);
    },
  );

  test('S-31203 applying the same batch twice stores one row', () async {
    final harness = _Harness(store: newStore());
    final paths = harness.newPaths(harness.newEngine());

    await paths.applyExercisesDown(_vaBatch(0, _g1));
    await paths.applyExercisesDown(_vaBatch(0, _g1));

    final contents = await harness.store.readAll();
    expect(
      [for (final row in contents.exerciseBatches) row.recordId],
      ['exb-v-a-0'],
    );
  });

  test(
    'S-31204 a newer complete version replaces the active one and prunes the old rows',
    () async {
      final harness = _Harness(store: newStore());
      final paths = harness.newPaths(harness.newEngine());

      await paths.applyExercisesDown(_vaBatch(0, _g1));
      await paths.applyExercisesDown(_vaBatch(1, _g1));

      final newer = await paths.applyExercisesDown(_vbBatch(_g2));
      expect(newer.stored, isTrue);
      expect(newer.activated, isTrue);
      expect(paths.exercisesVersion, 'v-b');
      expect(_ids(paths.fallbackExercises), ['e4', 'e5']);

      final contents = await harness.store.readAll();
      expect(
        [for (final row in contents.exerciseBatches) row.catalogVersion],
        ['v-b'],
      );
    },
  );

  test(
    'S-31205 a half version does not replace the active list until its last batch arrives',
    () async {
      final harness = _Harness(store: newStore());
      final paths = harness.newPaths(harness.newEngine());

      await paths.applyExercisesDown(_vaBatch(0, _g1));
      await paths.applyExercisesDown(_vaBatch(1, _g1));

      final half = await paths.applyExercisesDown(_vdBatch(0));
      expect(half.stored, isTrue);
      expect(half.activated, isFalse);
      expect(paths.exercisesVersion, 'v-a');
      expect(_ids(paths.fallbackExercises), ['e1', 'e2', 'e3']);
      expect([
        for (final row in (await harness.store.readAll()).exerciseBatches)
          row.recordId,
      ], unorderedEquals(['exb-v-a-0', 'exb-v-a-1', 'exb-v-d-0']));

      final finished = await paths.applyExercisesDown(_vdBatch(1));
      expect(finished.stored, isTrue);
      expect(finished.activated, isTrue);
      expect(paths.exercisesVersion, 'v-d');
      expect(_ids(paths.fallbackExercises), ['e4', 'e5', 'e3']);
      expect([
        for (final row in (await harness.store.readAll()).exerciseBatches)
          row.recordId,
      ], unorderedEquals(['exb-v-d-0', 'exb-v-d-1']));
    },
  );

  test(
    'S-31206 a version older than the active list is dropped and nothing is stored',
    () async {
      final harness = _Harness(store: newStore());
      final paths = harness.newPaths(harness.newEngine());

      await paths.applyExercisesDown(_vaBatch(0, _g2));
      await paths.applyExercisesDown(_vaBatch(1, _g2));

      final older = await paths.applyExercisesDown(_vcBatch());
      expect(older.decision.accepted, isTrue);
      expect(older.stored, isFalse);
      expect(older.activated, isFalse);
      expect(paths.exercisesVersion, 'v-a');
      expect([
        for (final row in (await harness.store.readAll()).exerciseBatches)
          row.recordId,
      ], isNot(contains('exb-v-c-0')));
    },
  );

  test(
    'S-31207 a batch whose counts disagree with the stored rows is refused whole',
    () async {
      final harness = _Harness(store: newStore());
      final paths = harness.newPaths(harness.newEngine());

      await paths.applyExercisesDown(_vaBatch(0, _g1));

      final conflicting = _batchEnvelope(
        version: 'v-a',
        index: 1,
        batchCount: 3,
        totalCount: 3,
        generatedAt: _g1,
        exercises: [_exercise('e3')],
      );
      final result = await paths.applyExercisesDown(conflicting);
      expect(result.decision.accepted, isTrue);
      expect(result.stored, isFalse);
      expect(result.activated, isFalse);
      expect(
        [
          for (final row in (await harness.store.readAll()).exerciseBatches)
            row.recordId,
        ],
        ['exb-v-a-0'],
      );
      expect(paths.exercisesVersion, isNull);
    },
  );

  test(
    'S-31208a a relaunch restores the active version over the half one stored after it',
    () async {
      final harness = _Harness(store: newStore());
      final paths = harness.newPaths(harness.newEngine());

      await paths.applyExercisesDown(_vaBatch(0, _g1));
      await paths.applyExercisesDown(_vaBatch(1, _g1));
      await paths.applyExercisesDown(_vdBatch(0));

      final relaunched = harness.relaunch();
      await relaunched.restore();
      expect(relaunched.exercisesVersion, 'v-a');
      expect(_ids(relaunched.fallbackExercises), ['e1', 'e2', 'e3']);

      final e2 = relaunched.fallbackExercises.singleWhere(
        (exercise) => exercise.exerciseId == 'e2',
      );
      expect(
        e2.recommendedFor,
        ['resistance_lifting'],
        reason:
            "S-31212's relaunch half: e2's recommendedFor survives the store "
            'round trip and the restore',
      );
      final e1 = relaunched.fallbackExercises.singleWhere(
        (exercise) => exercise.exerciseId == 'e1',
      );
      expect(
        e1.recommendedFor,
        isEmpty,
        reason: "S-31212's relaunch half: e1 has no recommendedFor on the wire",
      );
    },
  );

  test(
    'S-31208b restore picks the greatest generatedAt among complete versions without a prune',
    () async {
      final harness = _Harness(store: newStore());
      await _appendVersion(harness.store, 'v-a', _g1);
      await _appendVersion(harness.store, 'v-b', _g2);

      final relaunched = harness.relaunch();
      await relaunched.restore();
      expect(relaunched.exercisesVersion, 'v-b');
      expect(_ids(relaunched.fallbackExercises), ['e4', 'e5']);
    },
  );

  test(
    'S-31208c a generatedAt tie is broken by the append sequence, not by the version name',
    () async {
      // Both versions generated at the same instant: whichever version was
      // appended last has the greater row sequence and wins. Run both orders
      // over fresh stores so the winner cannot be the version's name.
      const orders = <List<String>>[
        ['v-a', 'v-b'],
        ['v-b', 'v-a'],
      ];
      for (var i = 0; i < orders.length; i++) {
        final harness = _Harness(store: newStore(name: 'watch_session_tie_$i'));
        for (final version in orders[i]) {
          await _appendVersion(harness.store, version, _g1);
        }

        final relaunched = harness.relaunch();
        await relaunched.restore();
        expect(
          relaunched.exercisesVersion,
          orders[i].last,
          reason: 'a tie of generatedAt goes to the version appended last',
        );
        expect(
          _ids(relaunched.fallbackExercises),
          orders[i].last == 'v-b' ? ['e4', 'e5'] : ['e1', 'e2', 'e3'],
        );
      }
    },
  );

  test('S-31208d only a half version in the store restores nothing', () async {
    final harness = _Harness(store: newStore());
    await harness.store.append(
      _row(
        version: 'v-d',
        index: 0,
        batchCount: 2,
        totalCount: 3,
        generatedAt: _g2,
        exercises: [_exercise('e4'), _exercise('e5')],
      ),
    );

    final relaunched = harness.relaunch();
    await relaunched.restore();
    expect(relaunched.exercisesVersion, isNull);
    expect(relaunched.fallbackExercises, isEmpty);
  });

  test(
    'S-31209 two batches of one version interleaved at the awaits still activate the version',
    () async {
      final store = _GatedStore(newStore());
      final harness = _Harness(store: store);
      final paths = harness.newPaths(harness.newEngine());

      store.gate('exb-v-a-0');
      final first = paths.applyExercisesDown(_vaBatch(0, _g1));
      await _pumpUntil(() => store.gated);

      final second = await paths.applyExercisesDown(_vaBatch(1, _g1));
      expect(second.stored, isTrue);
      expect(second.activated, isFalse);

      store.release();
      final firstResult = await first;
      expect(firstResult.stored, isTrue);
      expect(firstResult.activated, isTrue);
      expect(paths.exercisesVersion, 'v-a');
      expect(_ids(paths.fallbackExercises), ['e1', 'e2', 'e3']);
    },
  );

  test(
    'S-31210 a half batch of an older version completing after a newer one activated does not activate',
    () async {
      final store = _GatedStore(newStore());
      final harness = _Harness(store: store);
      final paths = harness.newPaths(harness.newEngine());

      final batch0 = await paths.applyExercisesDown(_vaBatch(0, _g1));
      expect(batch0.stored, isTrue);
      expect(batch0.activated, isFalse);

      store.gate('exb-v-a-1');
      final batch1 = paths.applyExercisesDown(_vaBatch(1, _g1));
      await _pumpUntil(() => store.gated);

      final newer = await paths.applyExercisesDown(_vbBatch(_g2));
      expect(newer.stored, isTrue);
      expect(newer.activated, isTrue);
      expect(_ids(paths.fallbackExercises), ['e4', 'e5']);

      store.release();
      final lateResult = await batch1;
      expect(lateResult.stored, isTrue);
      expect(lateResult.activated, isFalse);
      expect(paths.exercisesVersion, 'v-b');
      expect(_ids(paths.fallbackExercises), ['e4', 'e5']);
    },
  );

  test(
    'S-31218 a batch generated at the same instant as the held list is accepted',
    () async {
      final harness = _Harness(store: newStore());
      final paths = harness.newPaths(harness.newEngine());

      await paths.applyExercisesDown(_vaBatch(0, _g1));
      await paths.applyExercisesDown(_vaBatch(1, _g1));
      expect(paths.exercisesVersion, 'v-a');

      // `_vcBatch()` is generated at exactly `_g1`, the instant the held `v-a`
      // list was generated: not before it, so rule 2 must not drop it.
      final same = await paths.applyExercisesDown(_vcBatch());
      expect(same.decision.accepted, isTrue);
      expect(same.stored, isTrue);
      expect(same.activated, isTrue);
      expect(paths.exercisesVersion, 'v-c');
      expect(_ids(paths.fallbackExercises), ['e5']);
    },
  );

  test(
    'S-31219 a batch whose total disagrees with a stored row of its version is refused',
    () async {
      final harness = _Harness(store: newStore());
      final paths = harness.newPaths(harness.newEngine());

      await paths.applyExercisesDown(_vaBatch(0, _g1));

      // Same batchCount as the stored row (2), a different totalCount (4 vs 3).
      final conflicting = _batchEnvelope(
        version: 'v-a',
        index: 1,
        batchCount: 2,
        totalCount: 4,
        generatedAt: _g1,
        exercises: [_exercise('e3')],
      );
      final result = await paths.applyExercisesDown(conflicting);
      expect(result.decision.accepted, isTrue);
      expect(result.stored, isFalse);
      expect(result.activated, isFalse);
      expect(
        [
          for (final row in (await harness.store.readAll()).exerciseBatches)
            row.recordId,
        ],
        ['exb-v-a-0'],
      );
      expect(paths.exercisesVersion, isNull);
    },
  );

  test(
    'S-31220 an older version that completes after a newer one activated does not replace it',
    () async {
      final store = _GatedStore(newStore());
      final harness = _Harness(store: store);
      final paths = harness.newPaths(harness.newEngine());

      // The older `v-c` is a single batch, so its re-read after the append is
      // complete; the gate holds its append until the newer `v-b` has
      // activated.
      store.gate('exb-v-c-0');
      final older = paths.applyExercisesDown(_vcBatch());
      await _pumpUntil(() => store.gated);

      final newer = await paths.applyExercisesDown(_vbBatch(_g2));
      expect(newer.stored, isTrue);
      expect(newer.activated, isTrue);
      expect(paths.exercisesVersion, 'v-b');

      store.release();
      final olderResult = await older;
      expect(olderResult.stored, isTrue);
      expect(olderResult.activated, isFalse);
      expect(paths.exercisesVersion, 'v-b');
      expect(_ids(paths.fallbackExercises), ['e4', 'e5']);
    },
  );

  test(
    'S-31221 re-sending a batch of the version that is already active activates nothing',
    () async {
      final harness = _Harness(store: newStore());
      final paths = harness.newPaths(harness.newEngine());

      await paths.applyExercisesDown(_vaBatch(0, _g1));
      await paths.applyExercisesDown(_vaBatch(1, _g1));
      expect(paths.exercisesVersion, 'v-a');

      final again = await paths.applyExercisesDown(_vaBatch(0, _g1));
      expect(again.stored, isTrue);
      expect(again.activated, isFalse);
      expect(paths.exercisesVersion, 'v-a');
      expect(_ids(paths.fallbackExercises), ['e1', 'e2', 'e3']);
      expect([
        for (final row in (await harness.store.readAll()).exerciseBatches)
          row.recordId,
      ], unorderedEquals(['exb-v-a-0', 'exb-v-a-1']));
    },
  );

  test(
    'S-31222 a version with a batch missing is not complete even when the counts add up',
    () async {
      final harness = _Harness(store: newStore());
      final paths = harness.newPaths(harness.newEngine());

      // batchCount 2, totalCount 2, but only batch 0 ever arrives: the counts
      // of what is held add up, the indexes do not.
      final half = await paths.applyExercisesDown(
        _batchEnvelope(
          version: 'v-m',
          index: 0,
          batchCount: 2,
          totalCount: 2,
          generatedAt: _g1,
          exercises: [_exercise('e1'), _exercise('e2')],
        ),
      );
      expect(half.stored, isTrue);
      expect(half.activated, isFalse);
      expect(paths.exercisesVersion, isNull);
      expect(paths.fallbackExercises, isEmpty);
    },
  );

  test(
    'S-31223 a version whose exercise count differs from its total is not complete',
    () async {
      final harness = _Harness(store: newStore());
      final paths = harness.newPaths(harness.newEngine());

      // Every batch index arrives, but the exercises sum to 3 while the total
      // says 5.
      final first = await paths.applyExercisesDown(
        _batchEnvelope(
          version: 'v-t',
          index: 0,
          batchCount: 2,
          totalCount: 5,
          generatedAt: _g1,
          exercises: [_exercise('e1'), _exercise('e2')],
        ),
      );
      expect(first.stored, isTrue);
      expect(first.activated, isFalse);

      final second = await paths.applyExercisesDown(
        _batchEnvelope(
          version: 'v-t',
          index: 1,
          batchCount: 2,
          totalCount: 5,
          generatedAt: _g1,
          exercises: [_exercise('e3')],
        ),
      );
      expect(second.stored, isTrue);
      expect(second.activated, isFalse);
      expect(paths.exercisesVersion, isNull);
    },
  );

  test(
    'S-31224 a stored row whose index lies outside its version is not a complete version at restore',
    () async {
      final harness = _Harness(store: newStore());
      // Written directly with `store.append(_row(...))` (the way S-31208b does)
      // because the validator would refuse such a batch on the wire.
      await harness.store.append(
        _row(
          version: 'v-o',
          index: 0,
          batchCount: 2,
          totalCount: 2,
          generatedAt: _g1,
          exercises: [_exercise('e1')],
        ),
      );
      await harness.store.append(
        _row(
          version: 'v-o',
          index: 5,
          batchCount: 2,
          totalCount: 2,
          generatedAt: _g1,
          exercises: [_exercise('e2')],
        ),
      );

      final relaunched = harness.relaunch();
      await relaunched.restore();
      expect(relaunched.exercisesVersion, isNull);
      expect(relaunched.fallbackExercises, isEmpty);
    },
  );

  test(
    'S-31225 a version whose batches carry different times is held as of its latest',
    () async {
      final harness = _Harness(store: newStore());
      final paths = harness.newPaths(harness.newEngine());

      // Batch 0 is generated at `_g3`, batch 1 arrives later with the OLDER
      // stamp `_g1`. No list is held when it arrives, so rule 2 does not drop
      // it — and the version must still be held as of `_g3`, its latest.
      final first = await paths.applyExercisesDown(
        _batchEnvelope(
          version: 'v-x',
          index: 0,
          batchCount: 2,
          totalCount: 2,
          generatedAt: _g3,
          exercises: [_exercise('e1')],
        ),
      );
      expect(first.stored, isTrue);
      expect(first.activated, isFalse);

      final second = await paths.applyExercisesDown(
        _batchEnvelope(
          version: 'v-x',
          index: 1,
          batchCount: 2,
          totalCount: 2,
          generatedAt: _g1,
          exercises: [_exercise('e2')],
        ),
      );
      expect(second.stored, isTrue);
      expect(second.activated, isTrue);
      expect(_ids(paths.fallbackExercises), ['e1', 'e2']);

      // A complete `v-c` generated at `_g2` is older than the held `_g3` and
      // must be dropped by rule 2.
      final older = await paths.applyExercisesDown(
        _batchEnvelope(
          version: 'v-c',
          index: 0,
          batchCount: 1,
          totalCount: 1,
          generatedAt: _g2,
          exercises: [_exercise('e5')],
        ),
      );
      expect(older.decision.accepted, isTrue);
      expect(older.stored, isFalse);
      expect(older.activated, isFalse);
      expect(paths.exercisesVersion, 'v-x');
    },
  );
}

void main() {
  group('Mock', () {
    _scenarios(({String? name}) => InMemoryWatchSessionStore());
  });

  group('Hive', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('wear_exercise_list_');
      Hive.init(tempDir.path);
    });

    tearDown(() async {
      await Hive.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    _scenarios(
      ({String? name}) =>
          HiveWatchSessionStore(name: name ?? 'watch_session_list'),
    );
  });
}
