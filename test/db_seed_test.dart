// Pipeline schema documentation validation test.
//
// This test is intentionally NOT a behavior test for the live app — the app
// no longer ships a SQLite runtime. Its sole purpose is to validate that
// the pipeline's schema/seed documentation (the SQL files at
// `scripts/sqlite_schema.sql` and `scripts/sqlite_seed.sql`) remains valid,
// executable SQL. The agent pipeline references these files as the canonical
// data-model contract; this test proves the contract has not drifted.
//
// The test deliberately reads the SQL files from the repository directly
// (no Flutter asset bundle) and runs them through an in-memory
// `sqflite_common_ffi` database that never leaves the test process.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/constants/metric_ids.dart';
import 'package:omnitrain/data/models/models.dart';
import 'package:omnitrain/mock/seed_data.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void _initFfi() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
}

/// Split a SQL script into individual statements.
///
/// Reuses the executor-style split that the previous `DatabaseProvider`
/// used for the same files, inlined here so this test stays independent of
/// the now-retired app source files. Strips block + line comments and
/// respects single-quoted strings so semicolons inside string literals
/// don't terminate statements early.
Iterable<String> _splitStatements(String sql) sync* {
  var cleaned = sql.replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '');
  final lines = cleaned.split(RegExp(r'\r?\n'));
  cleaned = lines
      .map((l) => l.replaceFirst(RegExp(r'\s*--.*$'), ''))
      .where((l) => l.trim().isNotEmpty)
      .join('\n');

  final buffer = StringBuffer();
  var inSingleQuotedString = false;

  for (var i = 0; i < cleaned.length; i++) {
    final char = cleaned[i];
    if (char == "'") {
      buffer.write(char);
      if (inSingleQuotedString &&
          i + 1 < cleaned.length &&
          cleaned[i + 1] == "'") {
        buffer.write("'");
        i++;
        continue;
      }
      inSingleQuotedString = !inSingleQuotedString;
      continue;
    }
    if (char == ';' && !inSingleQuotedString) {
      final stmt = buffer.toString().trim();
      if (stmt.isNotEmpty) yield stmt;
      buffer.clear();
      continue;
    }
    buffer.write(char);
  }
  final tail = buffer.toString().trim();
  if (tail.isNotEmpty) yield tail;
}

/// Filter the statements that the live `DatabaseProvider` would have
/// executed — skip transaction control verbs and the FK pragma that the
/// execution layer applies implicitly.
List<String> _executableStatements(String sql) {
  return _splitStatements(sql).where((s) {
    final lower = s.toLowerCase();
    if (lower.startsWith('pragma')) return false;
    if (lower == 'begin transaction' || lower == 'commit') return false;
    return true;
  }).toList();
}

/// Opens a fresh in-memory database holding the schema contract, with
/// foreign keys on, exactly as the pipeline test below executes it. Opens
/// through the FFI factory directly, leaving sqflite's global default alone.
Future<Database> _openSchemaDatabase() async {
  sqfliteFfiInit();
  final schemaSql = await File(
    '${Directory.current.path}/scripts/sqlite_schema.sql',
  ).readAsString();
  final db = await databaseFactoryFfi.openDatabase(
    inMemoryDatabasePath,
    options: OpenDatabaseOptions(
      version: 1,
      singleInstance: false,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
    ),
  );
  for (final stmt in _executableStatements(schemaSql)) {
    await db.execute(stmt);
  }
  return db;
}

/// The database's refusal of [row], or `null` when [table] accepts it. Lets a
/// refused model row fail an assertion instead of escaping as an exception.
Future<DatabaseException?> _insertRefusal(
  Database db,
  String table,
  Map<String, Object?> row,
) async {
  try {
    await db.insert(table, row);
    return null;
  } on DatabaseException catch (refusal) {
    return refusal;
  }
}

Future<Set<String>> _columnsOf(Database db, String table) async {
  final rows = await db.rawQuery('PRAGMA table_info($table)');
  return rows.map((row) => row['name'] as String).toSet();
}

const _sqlSession = 's-sql-1';
const _sqlSecondSession = 's-sql-2';

Future<void> _insertSession(Database db) async {
  await db.insert('app_training_session', {
    'id': _sqlSession,
    'owner_user_id': 'user-1',
    'started_at_ms': 1000,
    'ended_at_ms': 5000,
    'created_at_ms': 1000,
    'updated_at_ms': 5000,
  });
}

/// A second session, so one estimated and one measured energy row can both
/// exist.
Future<void> _insertSecondSession(Database db) async {
  await db.insert('app_training_session', {
    'id': _sqlSecondSession,
    'owner_user_id': 'user-1',
    'started_at_ms': 1000,
    'ended_at_ms': 5000,
    'created_at_ms': 1000,
    'updated_at_ms': 5000,
  });
}

/// The parent rows one effort observation needs: a session, its segment, a
/// timed effort, and the metric definitions and unit the rows name.
Future<void> _insertEffortFixture(Database db) async {
  await _insertSession(db);
  await db.insert('app_session_segment', {
    'id': 'seg-sql-1',
    'session_id': _sqlSession,
    'order_index': 0,
    'segment_type': 'workout',
    'created_at_ms': 1000,
    'updated_at_ms': 1000,
  });
  await db.insert('app_segment_effort', {
    'id': 'eff-sql-1',
    'segment_id': 'seg-sql-1',
    'order_index': 0,
    'effort_kind': 'timed',
    'created_at_ms': 1000,
    'updated_at_ms': 1000,
  });
  for (final row in [
    {'id': MetricIds.distance, 'key': 'distance', 'data_type': 'real'},
    {'id': MetricIds.reps, 'key': 'reps', 'data_type': 'int'},
    {'id': MetricIds.weight, 'key': 'weight', 'data_type': 'real'},
    {'id': MetricIds.extraWeight, 'key': 'extra-weight', 'data_type': 'real'},
  ]) {
    await db.insert('app_metric_definition', {
      ...row,
      'name': row['key'],
      'created_at_ms': 1000,
    });
  }
  for (final row in [
    {'id': MetricIds.unitMeters, 'key': 'm', 'name': 'metres'},
    {'id': MetricIds.unitReps, 'key': 'reps', 'name': 'reps'},
    {'id': MetricIds.unitKg, 'key': 'kg', 'name': 'kilograms'},
  ]) {
    await db.insert('app_unit', {...row, 'created_at_ms': 1000});
  }
}

/// A raw observation row for the fixture effort, with the keys
/// `EffortObservation.toMap` writes.
Map<String, Object?> _observationRow({
  required String id,
  required String metricId,
  Object? valueInt,
  Object? valueReal,
  Object? valueText,
  Object? valueBool,
  String? valueSource,
}) => {
  'id': id,
  'effort_id': 'eff-sql-1',
  'metric_id': metricId,
  'value_int': valueInt,
  'value_real': valueReal,
  'value_text': valueText,
  'value_bool': valueBool,
  'value_source': valueSource,
  'created_at_ms': 1000,
  'updated_at_ms': 1000,
};

/// One summary per scope, plus a measured zero step count (D-125).
List<SensorSummary> _sampleSummaries() => [
  SensorSummary(
    sessionId: _sqlSession,
    scope: SensorSummary.scopeSession,
    targetId: _sqlSession,
    windowStartMs: 1000,
    windowEndMs: 5000,
    avgHeartRateBpm: 143,
    maxHeartRateBpm: 180,
    createdAtMs: 6000,
  ),
  SensorSummary(
    sessionId: _sqlSession,
    scope: SensorSummary.scopeEffort,
    targetId: 'eff-bench',
    windowStartMs: 3000,
    windowEndMs: 4000,
    avgHeartRateBpm: 130,
    maxHeartRateBpm: 150,
    createdAtMs: 6000,
  ),
  SensorSummary(
    sessionId: _sqlSession,
    scope: SensorSummary.scopeTimedInstance,
    targetId: 'ti-run',
    windowStartMs: 1000,
    windowEndMs: 2000,
    avgHeartRateBpm: 140,
    maxHeartRateBpm: 160,
    steps: 3200,
    createdAtMs: 6000,
  ),
  SensorSummary(
    sessionId: _sqlSession,
    scope: SensorSummary.scopeTimedInstance,
    targetId: 'ti-walk',
    windowStartMs: 2000,
    windowEndMs: 2100,
    steps: 0,
    createdAtMs: 6000,
  ),
  SensorSummary(
    sessionId: _sqlSession,
    scope: SensorSummary.scopeRoundInstance,
    targetId: 'ri-1',
    windowStartMs: 2500,
    windowEndMs: 2800,
    avgHeartRateBpm: 160,
    maxHeartRateBpm: 170,
    createdAtMs: 6000,
  ),
];

/// One estimated row and one measured row, over two sessions.
List<SessionEnergy> _sampleSessionEnergy() => [
  SessionEnergy(
    sessionId: _sqlSession,
    activeKcal: 31.835555555555555,
    source: SessionEnergy.sourceEstimated,
    bodyWeightKg: 80.0,
    updatedAtMs: 6000,
  ),
  SessionEnergy(
    sessionId: _sqlSecondSession,
    activeKcal: 250.4,
    source: SessionEnergy.sourceMeasured,
    updatedAtMs: 6000,
  ),
];

/// The wrist route of the fixture session: three fixes, walking north-east.
SessionRoute _sampleSessionRoute({String sessionId = _sqlSession}) =>
    SessionRoute(
      sessionId: sessionId,
      startedAtMs: 1000,
      updatedAtMs: 6000,
      points: const [
        SessionRoutePoint(tMs: 5000, lat: 51.5, lon: -0.1),
        SessionRoutePoint(tMs: 15000, lat: 51.50018, lon: -0.1),
        SessionRoutePoint(tMs: 25000, lat: 51.50036, lon: -0.09965),
      ],
    );

/// The wrist heart-rate series of the fixture session: four readings.
SessionHeartRate _sampleSessionHeartRate({String sessionId = _sqlSession}) =>
    SessionHeartRate(
      sessionId: sessionId,
      startedAtMs: 1000,
      updatedAtMs: 6000,
      points: const [
        SessionHeartRatePoint(tMs: 5000, bpm: 96),
        SessionHeartRatePoint(tMs: 15000, bpm: 118.5),
        SessionHeartRatePoint(tMs: 25000, bpm: 131),
        SessionHeartRatePoint(tMs: 35000, bpm: 127.5),
      ],
    );

/// A wrist event, a session end, and each phone annotation kind.
List<WatchInboxEntry> _sampleInboxEntries() => [
  WatchInboxEntry(
    entryId: 'e-set1',
    watchSessionId: _sqlSession,
    kind: WatchInboxEntry.kindSet,
    origin: WatchInboxEntry.originWatch,
    payload: {
      'eventId': 'e-set1',
      'entryId': 'e-set1',
      'kind': 'set',
      'reps': 5,
      'loadKg': 80,
    },
    receivedAtMs: 7000,
    appliedAtMs: 7100,
  ),
  WatchInboxEntry(
    entryId: 'end-$_sqlSession',
    watchSessionId: _sqlSession,
    kind: WatchInboxEntry.kindSessionEnd,
    origin: WatchInboxEntry.originWatch,
    payload: {'kind': 'session_end', 'status': 'completed'},
    receivedAtMs: 7001,
  ),
  WatchInboxEntry(
    entryId: WatchInboxEntry.phoneRatingId(_sqlSession),
    watchSessionId: _sqlSession,
    kind: WatchInboxEntry.kindPhoneRating,
    origin: WatchInboxEntry.originPhone,
    payload: {'rating': 3},
    receivedAtMs: 7002,
  ),
  WatchInboxEntry(
    entryId: WatchInboxEntry.phoneChangeId('chg-1', 0),
    watchSessionId: _sqlSession,
    kind: WatchInboxEntry.kindPhoneCorrection,
    origin: WatchInboxEntry.originPhone,
    payload: {
      'kind': 'correct_entry',
      'entryId': 'e-set1',
      'correction': {'reps': 6},
    },
    receivedAtMs: 7003,
  ),
  WatchInboxEntry(
    entryId: WatchInboxEntry.phoneChangeId('chg-1', 1),
    watchSessionId: _sqlSession,
    kind: WatchInboxEntry.kindPhoneDeletion,
    origin: WatchInboxEntry.originPhone,
    payload: {'kind': 'delete_entry', 'entryId': 'e-set2'},
    receivedAtMs: 7004,
  ),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Pipeline schema documentation', () {
    test('sqlite_schema.sql and sqlite_seed.sql execute against an in-memory '
        'test database and produce the documented seed rows', () async {
      _initFfi();

      // Repo root is the parent of `test/` — load the SQL files directly
      // from disk, the way the agent pipeline docs reference them, not
      // through any live app source file.
      final repoRoot = Directory.current.path;
      final schemaSql = await File(
        '$repoRoot/scripts/sqlite_schema.sql',
      ).readAsString();
      final seedSql = await File(
        '$repoRoot/scripts/sqlite_seed.sql',
      ).readAsString();

      final db = await databaseFactory.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(
          version: 1,
          onConfigure: (db) async {
            await db.execute('PRAGMA foreign_keys = ON');
          },
        ),
      );

      for (final stmt in _executableStatements(schemaSql)) {
        await db.execute(stmt);
      }
      for (final stmt in _executableStatements(seedSql)) {
        await db.execute(stmt);
      }

      // Sanity-check the seed output. These rows come from the seed file,
      // not from any app source — if the pipeline docs drift, these
      // assertions fail first.
      final units = await db.query(
        'app_unit',
        where: 'key = ?',
        whereArgs: ['kg'],
      );
      expect(units, isNotEmpty, reason: 'app_unit seed for kg is missing');

      final cmUnits = await db.query(
        'app_unit',
        where: 'id = ?',
        whereArgs: ['unit-cm'],
      );
      expect(
        cmUnits,
        isNotEmpty,
        reason: 'app_unit seed for unit-cm is missing',
      );

      final pctUnits = await db.query(
        'app_unit',
        where: 'id = ?',
        whereArgs: ['unit-pct'],
      );
      expect(
        pctUnits,
        isNotEmpty,
        reason: 'app_unit seed for unit-pct is missing',
      );

      final metrics = await db.query(
        'app_metric_definition',
        where: 'key = ?',
        whereArgs: ['reps'],
      );
      expect(
        metrics,
        isNotEmpty,
        reason: 'app_metric_definition seed for reps is missing',
      );

      final profileTables = await db.query(
        'sqlite_master',
        where: 'type = ? AND name = ?',
        whereArgs: ['table', 'app_user_profile'],
      );
      expect(
        profileTables,
        isNotEmpty,
        reason: 'app_user_profile table missing from schema',
      );

      final measurementTables = await db.query(
        'sqlite_master',
        where: 'type = ? AND name = ?',
        whereArgs: ['table', 'app_body_measurement_entry'],
      );
      expect(
        measurementTables,
        isNotEmpty,
        reason: 'app_body_measurement_entry table missing from schema',
      );

      await db.close();
    });

    // Plan 33, Phase A part 2 (S-9): the muscle hierarchy is part of the SQL
    // contract the schema/seed documentation defines.
    test('S-9 app_muscle_group carries parent_id and seeds the 27 groups the '
        'taxonomy defines', () async {
      final db = await _openSchemaDatabase();

      expect(
        await _columnsOf(db, 'app_muscle_group'),
        contains('parent_id'),
        reason: 'app_muscle_group must carry the parent region column',
      );

      final seedSql = await File(
        '${Directory.current.path}/scripts/sqlite_seed.sql',
      ).readAsString();
      for (final stmt in _executableStatements(seedSql)) {
        await db.execute(stmt);
      }

      final groups = await db.query('app_muscle_group');
      expect(groups, hasLength(27));

      final legs = await db.query(
        'app_muscle_group',
        where: 'name = ?',
        whereArgs: ['Legs'],
      );
      final quadriceps = await db.query(
        'app_muscle_group',
        where: 'name = ?',
        whereArgs: ['Quadriceps'],
      );
      expect(legs.single['parent_id'], isNull, reason: 'Legs is a region');
      expect(quadriceps.single['parent_id'], equals(legs.single['id']));

      // S-18808: the SQL contract carries Shins under Legs, exactly once.
      final shins = await db.query(
        'app_muscle_group',
        where: 'name = ?',
        whereArgs: ['Shins'],
      );
      expect(shins, hasLength(1));
      expect(shins.single['parent_id'], equals(legs.single['id']));

      // S-18910: the SQL contract carries the three muscles under their
      // regions, exactly once each.
      for (final entry in const {
        'Brachialis': 'Arms',
        'Rotator cuff': 'Shoulders',
        'Abductors': 'Legs',
      }.entries) {
        final muscle = await db.query(
          'app_muscle_group',
          where: 'name = ?',
          whereArgs: [entry.key],
        );
        final region = await db.query(
          'app_muscle_group',
          where: 'name = ?',
          whereArgs: [entry.value],
        );
        expect(muscle, hasLength(1), reason: '${entry.key} is seeded once');
        expect(
          muscle.single['parent_id'],
          equals(region.single['id']),
          reason: '${entry.key} hangs off ${entry.value}',
        );
      }

      await db.close();
    });

    // Plan 115b, D-19005: the SQL contract names the same equipment rows the
    // bundled seed defines (S-19003).
    test('S-19003 app_equipment carries the 12 equipment names the seed '
        'defines', () async {
      final db = await _openSchemaDatabase();

      final seedSql = await File(
        '${Directory.current.path}/scripts/sqlite_seed.sql',
      ).readAsString();
      for (final stmt in _executableStatements(seedSql)) {
        await db.execute(stmt);
      }

      final rows = await db.query('app_equipment');
      expect(rows, hasLength(12));
      expect(
        rows.map((row) => row['name'] as String).toSet(),
        equals(SeedData.sampleEquipment.map((e) => e.name).toSet()),
      );

      await db.close();
    });

    // Plan 118, D-19208: the SQL contract carries the Conditioning discipline
    // under Resistance / Lifting, exactly once, and the seed stays idempotent.
    test(
      'S-19203 app_discipline carries Conditioning under resistance_lifting',
      () async {
        final db = await _openSchemaDatabase();

        final seedSql = await File(
          '${Directory.current.path}/scripts/sqlite_seed.sql',
        ).readAsString();
        for (final stmt in _executableStatements(seedSql)) {
          await db.execute(stmt);
        }

        Future<List<Map<String, Object?>>> conditioningRows() => db.rawQuery(
          'SELECT d.name, c.key FROM app_discipline d '
          'JOIN app_sport_category c ON d.category_id = c.id '
          "WHERE d.key = 'conditioning'",
        );

        final rows = await conditioningRows();
        expect(rows, hasLength(1));
        expect(rows.single['name'], 'Conditioning');
        expect(rows.single['key'], 'resistance_lifting');

        // The NOT EXISTS guard makes a second seed run a no-op.
        for (final stmt in _executableStatements(seedSql)) {
          await db.execute(stmt);
        }
        expect(await conditioningRows(), hasLength(1));

        await db.close();
      },
    );
  });

  // Stats PR 2, Phase 2 (D-131 / D-132): the watch-capture tables belong to
  // the contract, and their models cannot drift away from them.
  group('Watch capture schema contract (D-131 / D-132)', () {
    late Database db;

    setUp(() async {
      db = await _openSchemaDatabase();
    });

    tearDown(() async {
      await db.close();
    });

    test(
      'D-131/D-132 app_sensor_summary and app_watch_inbox_entry exist, '
      'and every toMap key of their models is one of their columns',
      () async {
        for (final table in ['app_sensor_summary', 'app_watch_inbox_entry']) {
          final rows = await db.query(
            'sqlite_master',
            where: 'type = ? AND name = ?',
            whereArgs: ['table', table],
          );
          expect(rows, isNotEmpty, reason: '$table missing from schema');
        }

        final summaryColumns = await _columnsOf(db, 'app_sensor_summary');
        for (final summary in _sampleSummaries()) {
          expect(
            summary.toMap().keys.toSet().difference(summaryColumns),
            isEmpty,
            reason:
                'D-131: SensorSummary.toMap writes keys app_sensor_summary '
                'lacks',
          );
        }
        final inboxColumns = await _columnsOf(db, 'app_watch_inbox_entry');
        for (final entry in _sampleInboxEntries()) {
          expect(
            entry.toMap().keys.toSet().difference(inboxColumns),
            isEmpty,
            reason:
                'D-132: WatchInboxEntry.toMap writes keys '
                'app_watch_inbox_entry lacks',
          );
        }
      },
    );

    test('D-131/D-132 every model row inserts as toMap writes it and reads '
        'back as the same model', () async {
      await _insertSession(db);
      for (final summary in _sampleSummaries()) {
        expect(
          await _insertRefusal(db, 'app_sensor_summary', summary.toMap()),
          isNull,
          reason: 'D-131: app_sensor_summary accepts ${summary.id} as-is',
        );
      }
      for (final entry in _sampleInboxEntries()) {
        expect(
          await _insertRefusal(db, 'app_watch_inbox_entry', entry.toMap()),
          isNull,
          reason: 'D-132: app_watch_inbox_entry accepts ${entry.entryId} as-is',
        );
      }

      final summaries = _sampleSummaries()
        ..sort((a, b) => a.id.compareTo(b.id));
      final summaryRows = await db.query('app_sensor_summary', orderBy: 'id');
      expect(
        [
          for (final row in summaryRows) {...row},
        ],
        [for (final summary in summaries) summary.toMap()],
        reason: 'D-131: app_sensor_summary stores what toMap writes',
      );
      expect(
        [
          for (final row in summaryRows)
            SensorSummary.fromMap({...row}).toMap(),
        ],
        [for (final summary in summaries) summary.toMap()],
        reason: 'D-131: model ↔ app_sensor_summary round trip',
      );

      final entries = _sampleInboxEntries()
        ..sort((a, b) => a.entryId.compareTo(b.entryId));
      final inboxRows = await db.query(
        'app_watch_inbox_entry',
        orderBy: 'entry_id',
      );
      expect(
        [
          for (final row in inboxRows) {...row},
        ],
        [for (final entry in entries) entry.toMap()],
        reason: 'D-132: app_watch_inbox_entry stores what toMap writes',
      );
      expect(
        [
          for (final row in inboxRows)
            WatchInboxEntry.fromMap({...row}).toMap(),
        ],
        [for (final entry in entries) entry.toMap()],
        reason: 'D-132: model ↔ app_watch_inbox_entry round trip',
      );
    });

    test('D-131 the CHECK constraints refuse a zero heart rate, an average '
        'above the maximum, steps outside a timed entry and an empty '
        'row', () async {
      await _insertSession(db);
      Map<String, Object?> sample(String scope) => _sampleSummaries()
          .firstWhere((summary) => summary.scope == scope)
          .toMap();
      final session = sample(SensorSummary.scopeSession);
      final timed = sample(SensorSummary.scopeTimedInstance);
      final round = sample(SensorSummary.scopeRoundInstance);
      Future<void> refused(Map<String, Object?> row, String rule) async {
        await expectLater(
          db.insert('app_sensor_summary', row),
          throwsA(isA<DatabaseException>()),
          reason: 'D-131: app_sensor_summary refuses $rule',
        );
      }

      await refused({
        ...round,
        'avg_heart_rate_bpm': 0.0,
        'max_heart_rate_bpm': 0.0,
      }, 'a zero heart rate');
      await refused({
        ...round,
        'avg_heart_rate_bpm': 171.0,
      }, 'an average above the maximum');
      await refused({...round, 'steps': 40}, 'steps on a round');
      await refused({
        ...round,
        'avg_heart_rate_bpm': null,
        'max_heart_rate_bpm': null,
      }, 'an empty row');
      await refused({
        ...round,
        'max_heart_rate_bpm': null,
      }, 'an average without a maximum');
      await refused({...timed, 'steps': -1}, 'negative steps');
      await refused({
        ...round,
        'scope': 'set_block',
        'id': 'sensor-set_block-ri-1',
      }, 'an unknown scope');
      await refused({
        ...round,
        'id': 'sensor-round_instance-ri-9',
      }, 'an id not derived from its scope and target');
      await refused({
        ...session,
        'target_id': 's-elsewhere',
        'id': 'sensor-session-s-elsewhere',
      }, 'a session summary for another session');
      await refused({
        ...round,
        'window_end_ms': (round['window_start_ms'] as int) - 1,
      }, 'a window that ends before it starts');
      await refused({...round, 'source': 'phone'}, 'an unknown source');
      await refused({
        ...round,
        'session_id': 's-missing',
      }, 'a summary of a session that does not exist');

      await db.insert('app_sensor_summary', round);
      await refused({
        ...round,
        'created_at_ms': 1,
      }, 'a second row for the same scope and target');
      expect(await db.query('app_sensor_summary'), hasLength(1));
    });

    test(
      'D-132 the CHECK constraints refuse a kind outside its origin\'s '
      'vocabulary and phone ids that are not the deterministic ones',
      () async {
        Map<String, Object?> sample(String kind) => _sampleInboxEntries()
            .firstWhere((entry) => entry.kind == kind)
            .toMap();
        final wrist = sample(WatchInboxEntry.kindSet);
        final rating = sample(WatchInboxEntry.kindPhoneRating);
        final correction = sample(WatchInboxEntry.kindPhoneCorrection);
        Future<void> refused(Map<String, Object?> row, String rule) async {
          await expectLater(
            db.insert('app_watch_inbox_entry', row),
            throwsA(isA<DatabaseException>()),
            reason: 'D-132: app_watch_inbox_entry refuses $rule',
          );
        }

        await refused({
          ...wrist,
          'origin': 'phone',
        }, 'a wrist event as the phone\'s');
        await refused({
          ...wrist,
          'kind': 'nutrition_log',
        }, 'a kind it never stages');
        await refused({...wrist, 'origin': 'wear'}, 'an unknown origin');
        await refused({
          ...rating,
          'origin': 'watch',
        }, 'a phone annotation from the watch');
        await refused({
          ...rating,
          'entry_id': 'phone-rating-s-other',
        }, 'a phone rating under another session\'s id');
        await refused({
          ...correction,
          'entry_id': 'e-set2',
        }, 'a phone change not keyed by its change');

        await db.insert('app_watch_inbox_entry', wrist);
        await refused({
          ...wrist,
          'received_at_ms': 1,
        }, 'a second row with the same entry id');
        expect(await db.query('app_watch_inbox_entry'), hasLength(1));
      },
    );
  });

  // Plan 134a, Phase P1 (D-13401 / D-13402): a session's stored active energy
  // belongs to the contract, and its model cannot drift away from it.
  group('app_session_energy contract (D-13401 / D-13402)', () {
    late Database db;

    setUp(() async {
      db = await _openSchemaDatabase();
    });

    tearDown(() async {
      await db.close();
    });

    test(
      'D-13401 app_session_energy exists and every SessionEnergy.toMap key is '
      'one of its columns',
      () async {
        final rows = await db.query(
          'sqlite_master',
          where: 'type = ? AND name = ?',
          whereArgs: ['table', 'app_session_energy'],
        );
        expect(
          rows,
          isNotEmpty,
          reason: 'app_session_energy missing from schema',
        );

        final columns = await _columnsOf(db, 'app_session_energy');
        for (final energy in _sampleSessionEnergy()) {
          expect(
            energy.toMap().keys.toSet().difference(columns),
            isEmpty,
            reason:
                'D-13401: SessionEnergy.toMap writes keys '
                'app_session_energy lacks',
          );
        }
      },
    );

    test(
      'D-13401 every model row inserts as toMap writes it and reads back as '
      'the same model',
      () async {
        await _insertSession(db);
        await _insertSecondSession(db);
        final energy = _sampleSessionEnergy();
        for (final row in energy) {
          expect(
            await _insertRefusal(db, 'app_session_energy', row.toMap()),
            isNull,
            reason: 'D-13401: app_session_energy accepts ${row.sessionId}',
          );
        }

        final stored = await db.query(
          'app_session_energy',
          orderBy: 'session_id',
        );
        final sorted = energy
          ..sort((a, b) => a.sessionId.compareTo(b.sessionId));
        expect(
          [
            for (final row in stored) {...row},
          ],
          [for (final row in sorted) row.toMap()],
          reason: 'D-13401: app_session_energy stores what toMap writes',
        );
        expect(
          [
            for (final row in stored)
              SessionEnergy.fromMap({...row}).toMap(),
          ],
          [for (final row in sorted) row.toMap()],
          reason: 'D-13401: model ↔ app_session_energy round trip',
        );
      },
    );

    test(
      'D-13401 the CHECK constraints refuse a source outside the two, '
      'negative kcal, a measured row with a weight and an estimated row '
      'without one',
      () async {
        await _insertSession(db);
        final estimated = _sampleSessionEnergy()
            .firstWhere((row) => row.source == SessionEnergy.sourceEstimated)
            .toMap();
        final measured = {
          ...estimated,
          'source': SessionEnergy.sourceMeasured,
          'body_weight_kg': null,
        };
        Future<void> refused(Map<String, Object?> row, String rule) async {
          await expectLater(
            db.insert('app_session_energy', row),
            throwsA(isA<DatabaseException>()),
            reason: 'D-13401: app_session_energy refuses $rule',
          );
        }

        await refused({...estimated, 'source': 'phone'}, 'an unknown source');
        await refused({
          ...estimated,
          'active_kcal': -1.0,
        }, 'negative active kcal');
        await refused(
          {...measured, 'body_weight_kg': 80.0},
          'a measured row carrying a body weight',
        );
        await refused(
          {...estimated, 'body_weight_kg': null},
          'an estimated row without a body weight',
        );

        expect(await db.insert('app_session_energy', estimated), 1);
        expect(await db.query('app_session_energy'), hasLength(1));
      },
    );

    test('D-13401 deleting the session cascades its energy row', () async {
      await _insertSession(db);
      await _insertSecondSession(db);
      for (final row in _sampleSessionEnergy()) {
        await db.insert('app_session_energy', row.toMap());
      }

      await db.delete(
        'app_training_session',
        where: 'id = ?',
        whereArgs: [_sqlSession],
      );

      final rows = await db.query('app_session_energy');
      expect(rows, hasLength(1), reason: 'D-13401: ON DELETE CASCADE');
      expect(rows.single['session_id'], _sqlSecondSession);
    });
  });

  // Plan 328, Phase P2 (D-32804): a session's wrist route belongs to the
  // contract, and its model cannot drift away from it. `points` is JSON text.
  group('app_session_route contract (plan 328 D-32804)', () {
    late Database db;

    setUp(() async {
      db = await _openSchemaDatabase();
    });

    tearDown(() async {
      await db.close();
    });

    /// The route as `app_session_route` stores it: the model's map, with the
    /// points list written as JSON text.
    Map<String, Object?> routeRow(SessionRoute route) => {
      ...route.toMap(),
      'points': jsonEncode(route.toMap()['points']),
    };

    test(
      'D-32804 app_session_route exists and every SessionRoute.toMap key is '
      'one of its columns',
      () async {
        final rows = await db.query(
          'sqlite_master',
          where: 'type = ? AND name = ?',
          whereArgs: ['table', 'app_session_route'],
        );
        expect(rows, isNotEmpty, reason: 'app_session_route missing from schema');

        final columns = await _columnsOf(db, 'app_session_route');
        expect(
          _sampleSessionRoute().toMap().keys.toSet().difference(columns),
          isEmpty,
          reason:
              'D-32801: SessionRoute.toMap writes keys app_session_route lacks',
        );
      },
    );

    test(
      'D-32804 a route row inserts and reads back as the same model',
      () async {
        await _insertSession(db);
        final route = _sampleSessionRoute();

        expect(
          await _insertRefusal(db, 'app_session_route', routeRow(route)),
          isNull,
          reason: 'D-32804: app_session_route accepts the fixture route',
        );

        final stored = await db.query('app_session_route');
        expect(stored, hasLength(1));
        final row = stored.single;
        expect(
          jsonDecode(row['points'] as String),
          [
            [5000, 51.5, -0.1],
            [15000, 51.50018, -0.1],
            [25000, 51.50036, -0.09965],
          ],
          reason: 'D-32804: points is the JSON array the model writes',
        );
        final rebuilt = SessionRoute.fromMap({
          ...row,
          'points': jsonDecode(row['points'] as String),
        });
        expect(
          rebuilt.hasSameRoute(route),
          isTrue,
          reason: 'D-32801: model ↔ app_session_route round trip',
        );
        expect(rebuilt.updatedAtMs, route.updatedAtMs);
      },
    );

    test(
      'D-32804 negative started_at_ms and updated_at_ms are refused',
      () async {
        await _insertSession(db);
        final row = routeRow(_sampleSessionRoute());

        for (final bad in <Map<String, Object?>>[
          {...row, 'started_at_ms': -1},
          {...row, 'updated_at_ms': -1},
        ]) {
          await expectLater(
            db.insert('app_session_route', bad),
            throwsA(isA<DatabaseException>()),
            reason: 'D-32804: app_session_route refuses a negative instant',
          );
        }

        expect(await db.insert('app_session_route', row), 1);
        expect(await db.query('app_session_route'), hasLength(1));
      },
    );

    test('D-32804 points that are not JSON, or hold fewer than two points, '
        'are refused', () async {
      await _insertSession(db);
      final row = routeRow(_sampleSessionRoute());

      for (final points in <String>['not json', '[[0, 51.5, -0.1]]']) {
        await expectLater(
          db.insert('app_session_route', {...row, 'points': points}),
          throwsA(isA<DatabaseException>()),
          reason: 'D-32804: app_session_route refuses points $points',
        );
      }
      expect(await db.query('app_session_route'), isEmpty);
    });

    test('D-32804 deleting the session cascades its route row', () async {
      await _insertSession(db);
      await _insertSecondSession(db);
      await db.insert(
        'app_session_route',
        routeRow(_sampleSessionRoute()),
      );
      await db.insert(
        'app_session_route',
        routeRow(_sampleSessionRoute(sessionId: _sqlSecondSession)),
      );

      await db.delete(
        'app_training_session',
        where: 'id = ?',
        whereArgs: [_sqlSession],
      );

      final rows = await db.query('app_session_route');
      expect(rows, hasLength(1), reason: 'D-32804: ON DELETE CASCADE');
      expect(rows.single['session_id'], _sqlSecondSession);
    });
  });

  // Plan 349, Phase P2 (S-34903): a session's wrist heart-rate series belongs
  // to the contract, and its model cannot drift away from it. `points` is JSON
  // text.
  group('app_session_heart_rate contract (plan 349 S-34903)', () {
    late Database db;

    setUp(() async {
      db = await _openSchemaDatabase();
    });

    tearDown(() async {
      await db.close();
    });

    /// The series as `app_session_heart_rate` stores it: the model's map, with
    /// the points list written as JSON text.
    Map<String, Object?> seriesRow(SessionHeartRate series) => {
      ...series.toMap(),
      'points': jsonEncode(series.toMap()['points']),
    };

    test(
      'S-34903 app_session_heart_rate exists and every SessionHeartRate.toMap '
      'key is one of its columns',
      () async {
        final rows = await db.query(
          'sqlite_master',
          where: 'type = ? AND name = ?',
          whereArgs: ['table', 'app_session_heart_rate'],
        );
        expect(
          rows,
          isNotEmpty,
          reason: 'app_session_heart_rate missing from schema',
        );

        final columns = await _columnsOf(db, 'app_session_heart_rate');
        expect(
          _sampleSessionHeartRate().toMap().keys.toSet().difference(columns),
          isEmpty,
          reason:
              'D-34901: SessionHeartRate.toMap writes keys '
              'app_session_heart_rate lacks',
        );
      },
    );

    test(
      'S-34903 a series row inserts and reads back as the same model',
      () async {
        await _insertSession(db);
        final series = _sampleSessionHeartRate();

        expect(
          await _insertRefusal(db, 'app_session_heart_rate', seriesRow(series)),
          isNull,
          reason: 'D-34904: app_session_heart_rate accepts the fixture series',
        );

        final stored = await db.query('app_session_heart_rate');
        expect(stored, hasLength(1));
        final row = stored.single;
        expect(
          jsonDecode(row['points'] as String),
          [
            [5000, 96.0],
            [15000, 118.5],
            [25000, 131.0],
            [35000, 127.5],
          ],
          reason: 'D-34904: points is the JSON array the model writes',
        );
        final rebuilt = SessionHeartRate.fromMap({
          ...row,
          'points': jsonDecode(row['points'] as String),
        });
        expect(
          rebuilt.hasSameSeries(series),
          isTrue,
          reason: 'D-34901: model ↔ app_session_heart_rate round trip',
        );
        expect(rebuilt.updatedAtMs, series.updatedAtMs);
      },
    );

    test(
      'S-34903 negative started_at_ms and updated_at_ms are refused',
      () async {
        await _insertSession(db);
        final row = seriesRow(_sampleSessionHeartRate());

        for (final bad in <Map<String, Object?>>[
          {...row, 'started_at_ms': -1},
          {...row, 'updated_at_ms': -1},
        ]) {
          await expectLater(
            db.insert('app_session_heart_rate', bad),
            throwsA(isA<DatabaseException>()),
            reason:
                'D-34904: app_session_heart_rate refuses a negative instant',
          );
        }

        expect(await db.insert('app_session_heart_rate', row), 1);
        expect(await db.query('app_session_heart_rate'), hasLength(1));
      },
    );

    test(
      'S-34903 points that are not JSON, hold fewer than two, or more than '
      '360 are refused',
      () async {
        await _insertSession(db);
        final row = seriesRow(_sampleSessionHeartRate());

        final tooMany = jsonEncode([
          for (var i = 0; i < 361; i++) [i * 1000, 96.0],
        ]);
        for (final points in <String>[
          'not json',
          '[[0, 96.0]]',
          tooMany,
        ]) {
          await expectLater(
            db.insert('app_session_heart_rate', {...row, 'points': points}),
            throwsA(isA<DatabaseException>()),
            reason: 'D-34904: app_session_heart_rate refuses ${points.length} '
                'characters of points',
          );
        }
        expect(await db.query('app_session_heart_rate'), isEmpty);
      },
    );

    test('S-34903 deleting the session cascades its series row', () async {
      await _insertSession(db);
      await _insertSecondSession(db);
      await db.insert(
        'app_session_heart_rate',
        seriesRow(_sampleSessionHeartRate()),
      );
      await db.insert(
        'app_session_heart_rate',
        seriesRow(
          _sampleSessionHeartRate(sessionId: _sqlSecondSession),
        ),
      );

      await db.delete(
        'app_training_session',
        where: 'id = ?',
        whereArgs: [_sqlSession],
      );

      final rows = await db.query('app_session_heart_rate');
      expect(rows, hasLength(1), reason: 'D-34904: ON DELETE CASCADE');
      expect(rows.single['session_id'], _sqlSecondSession);
    });
  });

  // Plan 94 (PR 94a) Phase 2, D-4: the water tap ledger lives in the water row.
  group('Water tap ledger schema contract (plan 94 D-4)', () {
    late Database db;

    setUp(() async {
      db = await _openSchemaDatabase();
    });

    tearDown(() async {
      await db.close();
    });

    test('S-94a-9 app_water_log carries applied_tap_ids (default []), and '
        'WaterLogEntry agrees with it', () async {
      final info = await db.rawQuery('PRAGMA table_info(app_water_log)');
      final ledger = info.where((c) => c['name'] == 'applied_tap_ids');
      expect(ledger, hasLength(1), reason: 'D-4: column missing');
      expect(ledger.single['dflt_value'], "'[]'");
      expect(ledger.single['notnull'], 1);

      const withTap = WaterLogEntry(
        id: 'water-1',
        dateMs: 1,
        volumeMl: 250,
        createdAtMs: 2,
        updatedAtMs: 3,
        appliedTapIds: ['w-1'],
      );
      final legacy = WaterLogEntry.fromMap(<String, dynamic>{
        'id': 'water-2',
        'date_ms': 2,
        'volume_ml': 750,
        'created_at_ms': 2,
        'updated_at_ms': 3,
      });
      expect(legacy.appliedTapIds, isEmpty);

      final columns = await _columnsOf(db, 'app_water_log');
      for (final entry in [withTap, legacy]) {
        expect(
          entry.toMap().keys.toSet().difference(columns),
          isEmpty,
          reason: 'D-4: WaterLogEntry.toMap writes keys app_water_log lacks',
        );
        expect(
          await _insertRefusal(db, 'app_water_log', entry.toMap()),
          isNull,
          reason: 'D-4: app_water_log accepts ${entry.id} as-is',
        );
      }
      final stored = await db.query('app_water_log', orderBy: 'date_ms');
      expect(
        stored.map((r) => WaterLogEntry.fromMap(r).appliedTapIds).toList(),
        [
          ['w-1'],
          <String>[],
        ],
      );

      // A row inserted without the column reads back as an empty ledger.
      await db.insert('app_water_log', {
        'id': 'water-3',
        'date_ms': 3,
        'volume_ml': 0,
        'created_at_ms': 3,
        'updated_at_ms': 3,
      });
      final bare = await db.query(
        'app_water_log',
        where: 'date_ms = ?',
        whereArgs: [3],
      );
      expect(bare.single['applied_tap_ids'], '[]');
      expect(WaterLogEntry.fromMap(bare.single).appliedTapIds, isEmpty);
    });
  });

  // Stats PR 3a, Phase 1 (D-301, D-311): a distance records where it came
  // from, the column belongs to the contract, and the CHECK refuses a source
  // that could not have been written.
  group('Distance source schema contract (D-301 / D-311)', () {
    late Database db;

    setUp(() async {
      db = await _openSchemaDatabase();
      await _insertEffortFixture(db);
    });

    tearDown(() async {
      await db.close();
    });

    test(
      'D-311 app_effort_observation has value_source, and every toMap key of '
      'the model is one of its columns',
      () async {
        final columns = await _columnsOf(db, 'app_effort_observation');
        expect(columns, contains('value_source'));

        final written = EffortObservation(
          id: 'obs-eff-sql-1-0-distance',
          effortId: 'eff-sql-1',
          metricId: MetricIds.distance,
          unitId: MetricIds.unitMeters,
          valueReal: 4873.6,
          valueSource: EffortObservation.sourceEstimated,
          createdAtMs: 1000,
          updatedAtMs: 1000,
        ).toMap();
        expect(
          written.keys.toSet().difference(columns),
          isEmpty,
          reason:
              'D-311: EffortObservation.toMap writes keys '
              'app_effort_observation lacks',
        );
      },
    );

    test('S-803 the CHECK refuses a source on another metric and an unknown '
        'source, and accepts an estimate on a distance', () async {
      expect(
        await _insertRefusal(
          db,
          'app_effort_observation',
          _observationRow(
            id: 'obs-eff-sql-1-0-reps',
            metricId: MetricIds.reps,
            valueInt: 8,
            valueSource: EffortObservation.sourceEntered,
          ),
        ),
        isNotNull,
        reason: 'D-311: a source belongs to a metric-distance row',
      );
      expect(
        await _insertRefusal(
          db,
          'app_effort_observation',
          _observationRow(
            id: 'obs-eff-sql-1-0-distance',
            metricId: MetricIds.distance,
            valueReal: 1000.0,
            valueSource: 'manual',
          ),
        ),
        isNotNull,
        reason: 'D-311: the vocabulary is gps, entered, estimated',
      );
      expect(
        await _insertRefusal(
          db,
          'app_effort_observation',
          _observationRow(
            id: 'obs-eff-sql-1-0-distance',
            metricId: MetricIds.distance,
            valueReal: 3000.0,
            valueSource: EffortObservation.sourceEstimated,
          ),
        ),
        isNull,
        reason: 'D-311: an estimated distance is a storable row',
      );
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // S-861 — every row the app writes fits the contract
  // ══════════════════════════════════════════════════════════════════════════

  // `EffortObservation.toMap` writes `value_bool` on every row (0 or 1), so
  // the CHECK counts the value columns only and treats the flag as a flag.
  // Until it did, every row the phone wrote was refused (3a O-4, D-330).
  group('S-861 the SQL contract accepts what the app writes (D-330)', () {
    late Database db;

    setUp(() async {
      db = await _openSchemaDatabase();
      await _insertEffortFixture(db);
    });

    tearDown(() async {
      await db.close();
    });

    test('the five rows the app writes insert as written', () async {
      final rows = <EffortObservation>[
        EffortObservation(
          id: 'obs-eff-sql-1-0-reps',
          effortId: 'eff-sql-1',
          metricId: MetricIds.reps,
          unitId: MetricIds.unitReps,
          valueInt: 8,
          createdAtMs: 1000,
          updatedAtMs: 1000,
        ),
        EffortObservation(
          id: 'obs-eff-sql-1-1-reps',
          effortId: 'eff-sql-1',
          metricId: MetricIds.reps,
          unitId: MetricIds.unitReps,
          valueInt: 0,
          valueBool: true,
          createdAtMs: 1000,
          updatedAtMs: 1000,
        ),
        EffortObservation(
          id: 'obs-eff-sql-1-0-weight',
          effortId: 'eff-sql-1',
          metricId: MetricIds.weight,
          unitId: MetricIds.unitKg,
          valueReal: 60.0,
          createdAtMs: 1000,
          updatedAtMs: 1000,
        ),
        EffortObservation(
          id: 'obs-eff-sql-1-0-distance',
          effortId: 'eff-sql-1',
          metricId: MetricIds.distance,
          unitId: MetricIds.unitMeters,
          valueReal: 4873.6,
          valueSource: EffortObservation.sourceEstimated,
          createdAtMs: 1000,
          updatedAtMs: 1000,
        ),
        EffortObservation(
          id: 'obs-eff-sql-1-0-extra-weight',
          effortId: 'eff-sql-1',
          metricId: MetricIds.extraWeight,
          unitId: MetricIds.unitKg,
          valueReal: 5.0,
          createdAtMs: 1000,
          updatedAtMs: 1000,
        ),
      ];

      for (final row in rows) {
        expect(
          await _insertRefusal(db, 'app_effort_observation', row.toMap()),
          isNull,
          reason: 'D-330: the app wrote ${row.id} and the schema refused it',
        );
      }

      final stored = await db.query('app_effort_observation');
      expect(stored, hasLength(rows.length));
      expect(
        stored.firstWhere(
          (row) => row['id'] == 'obs-eff-sql-1-1-reps',
        )['value_bool'],
        1,
        reason: 'the skipped marker is stored as the flag it is',
      );
    });

    test('a row carrying two values is refused', () async {
      expect(
        await _insertRefusal(
          db,
          'app_effort_observation',
          _observationRow(
            id: 'obs-eff-sql-1-2-reps',
            metricId: MetricIds.reps,
            valueInt: 8,
            valueReal: 8.0,
          ),
        ),
        isNotNull,
        reason: 'D-330: at most one value column carries the value',
      );
    });
  });
}
