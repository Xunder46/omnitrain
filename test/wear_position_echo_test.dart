// The Wear wrist keeps its own exercise against a late phone snapshot: the
// echo rule (plan 317, D-31701).
//
// Plan: `docs/plans/2026-11-23-317-watch-position-echo-plan/
// 2026-11-23-317-watch-position-echo-plan.md`
//   S-31701 an echo of the slot just left, sent after the move, is held
//   S-31702 a snapshot built before the move is held
//   S-31703a just inside the window the echo is held
//   S-31703b exactly at the window the snapshot is the phone's own decision
//   S-31704 a snapshot naming a third slot is a real phone move and applies
//   S-31705 a snapshot that has caught up with the wrist changes nothing
//   S-31706 an echo of a slot left two moves ago is still held
//   S-31707 after going back, the slot just left the second time is held
//   S-31708 with no wrist move the snapshot's position applies
//   S-31709 a snapshot whose ladder no longer holds the wrist's slot applies
//           its own position
//   S-31710 an echo that also carries a phone entry and a rest timer keeps the
//           position and takes the news
//   S-31711 the owner's chain: hold logged on a, move to b, the echo, then the
//           next hold logged names sx-b (the Wear wrist has no work clock)
//   S-31712 a phone lifecycle move is never held
//   S-31713 a relaunch forgets the moves: the echo applies (the known limit)
//   S-31714 the diagnostics note: one `position_kept` on a held echo, none
//           otherwise, and no exercise name in the log's text
//   S-31715 both stacks read the same contract table, whole
//   S-31717 eight moves are kept: the first move's leave is remembered
//           through the eighth, so an echo of the slot it left is held
//   S-31718 a pick of the slot the wrist is already on records no move
//   S-31719 moves belong to their session: the previous session's memory
//           does not leak into the next (a), and the next session's first
//           wrist move drops it (b)
//   S-31714 extension a snapshot that has caught up with the wrist writes
//           no `position_kept` note
//
// The conditions (a)-(d) and the window edge are the contract table's cases;
// the 8-move memory has its own test (the 9th move evicts the first, so an
// echo of the slot it left applies). The table is
// `watch/contract/watch_position_echo_contract.json` — read, not restated.
//
// Plain `test()` throughout, no real-clock thresholds: the fixture clock is
// moved by hand. The contract group runs under the in-memory store and under
// Hive in a temp directory (Hive opened in `setUp`, closed in `tearDown`).

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:omnitrain/core/services/diagnostics_log.dart';
import 'package:omnitrain/core/services/diagnostics_storage.dart';
import 'package:omnitrain/core/sync_protocol/message_validator.dart';
import 'package:omnitrain/watch/logging/watch_logging_state.dart';
import 'package:omnitrain/watch/logging/watch_metric_stepping.dart';
import 'package:omnitrain/watch/session/hive_watch_session_store.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_records.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/session/watch_session_store.dart';

/// `watch/contract/watch_position_echo_contract.json`, parsed.
Map<String, Object?> _contract() =>
    (jsonDecode(
              File(
                '${Directory.current.path}/watch/contract/'
                'watch_position_echo_contract.json',
              ).readAsStringSync(),
            )
            as Map)
        .cast<String, Object?>();

List<Map<String, Object?>> _contractCases() => [
  for (final row in _contract()['cases']! as List)
    (row! as Map).cast<String, Object?>(),
];

final DateTime _base = DateTime.utc(2026, 1, 5, 10);

String _stamp(DateTime instant) => instant.toUtc().toIso8601String();

class _Clock {
  _Clock(this.now);
  DateTime now;
  DateTime call() => now;
}

/// The contract ladder's slots: `sessionExerciseId` is the slot id,
/// `exerciseId` is `ex-` plus the id, `name` is the id, and the capabilities
/// are `['time','hold']`.
Map<String, Object?> _slot(String id, {String? name}) => {
  'sessionExerciseId': id,
  'exerciseId': 'ex-$id',
  'name': name ?? id,
  'capabilities': ['time', 'hold'],
};

List<Map<String, Object?>> _ladder(
  List<String> ids, {
  String? Function(String id)? name,
}) => [for (final id in ids) _slot(id, name: name == null ? null : name(id))];

/// One phone `session_snapshot`, the payload shape
/// `test/watch_engine_stale_snapshot_test.dart` spells (validator on there and
/// here, so the shape is the protocol's).
Map<String, Object?> _snapshotEnvelope({
  required String sessionId,
  required String messageId,
  required String sentAt,
  required int currentExerciseIndex,
  required List<Map<String, Object?>> exercises,
  List<Map<String, Object?>> entries = const [],
  Map<String, Object?> timers = const {},
}) => {
  'protocolVersion': SyncProtocolValidator.protocolVersion,
  'messageId': messageId,
  'sessionId': sessionId,
  'type': 'session_snapshot',
  'origin': 'phone',
  'sentAt': sentAt,
  'payload': <String, Object?>{
    'sessionId': sessionId,
    'revision': 5,
    'status': WatchSessionStatus.active,
    'currentExerciseIndex': currentExerciseIndex,
    'exercises': exercises,
    'entries': entries,
    'timers': timers,
  },
};

/// One phone `session_lifecycle`, the shape
/// `test/watch_session_engine_test.dart`'s lifecycle helper spells.
Map<String, Object?> _lifecycleEnvelope({
  required String sessionId,
  required String messageId,
  required String sentAt,
  required int exerciseIndex,
}) => {
  'protocolVersion': SyncProtocolValidator.protocolVersion,
  'messageId': messageId,
  'sessionId': sessionId,
  'type': 'session_lifecycle',
  'origin': 'phone',
  'sentAt': sentAt,
  'payload': <String, Object?>{
    'state': WatchLifecycleState.exerciseAdvanced,
    'at': sentAt,
    'exerciseIndex': exerciseIndex,
  },
};

/// One entry the phone carries on a snapshot, the shape
/// `test/watch_engine_stale_snapshot_test.dart`'s `_carriedEntry` spells.
Map<String, Object?> _carriedSet({
  required String entryId,
  required String slotId,
  required int reps,
  required double loadKg,
  required String loggedAt,
}) => {
  'entryId': entryId,
  'eventId': entryId,
  'kind': 'set',
  'loggedAt': loggedAt,
  'sessionExerciseId': slotId,
  'exerciseId': 'ex-$slotId',
  'reps': reps,
  'loadKg': loadKg,
};

/// The protocol's shared schemas, keyed the way `$ref` addresses them.
SyncProtocolValidator _validator() {
  final root = Directory(
    '${Directory.current.path}/watch/sync_protocol/schemas',
  );
  return SyncProtocolValidator({
    for (final file in root.listSync(recursive: true).whereType<File>())
      if (file.path.endsWith('.json'))
        file.path.substring(root.path.length + 1).replaceAll(r'\', '/'):
            jsonDecode(file.readAsStringSync()),
  });
}

/// An engine over [store] on the fixture clock, the harness shape
/// `test/watch_engine_stale_snapshot_test.dart` runs.
WatchSessionEngine _engine(
  WatchSessionStore store,
  DateTime Function() clock, {
  DiagnosticsLog? diagnostics,
  void Function(Map<String, Object?> envelope)? onEmit,
}) => WatchSessionEngine(
  store,
  clock: clock,
  onEmit: onEmit,
  validator: _validator(),
  diagnostics: diagnostics,
);

/// Runs one contract case: the wrist starts on `start`, makes its own `moves`
/// at their `atMs` offsets, then the phone's one snapshot arrives.
Future<void> _runContractCase(
  Map<String, Object?> row,
  int caseIndex, {
  required WatchSessionStore Function({String? name}) newStore,
  DiagnosticsLog? diagnostics,
  String? storeName,
}) async {
  final clock = _Clock(_base);
  final engine = _engine(
    newStore(name: storeName),
    clock.call,
    diagnostics: diagnostics,
  );
  await engine.restore();

  final ladderIds = [
    for (final id in _contract()['ladder']! as List) id! as String,
  ];
  final session = await engine.createSession(
    modality: 'isometric_stretching',
    exercises: _ladder(ladderIds),
  );
  expect(
    session.exercises[session.currentExerciseIndex]['sessionExerciseId'],
    row['start'],
    reason: 'fixture: the session starts on ${row['start']}',
  );

  var moveNumber = 0;
  for (final move in row['moves']! as List) {
    final m = (move! as Map).cast<String, Object?>();
    clock.now = _base.add(Duration(milliseconds: m['atMs']! as int));
    expect(
      engine.currentExercise?['sessionExerciseId'],
      m['from'],
      reason: 'fixture: move $moveNumber starts from ${m['from']}',
    );
    expect(
      await engine.selectExercise(m['to']! as String),
      isNotNull,
      reason: 'fixture: the wrist moves to ${m['to']}',
    );
    moveNumber++;
  }

  final snapshotLadderIds = row['snapshotLadder'] == null
      ? ladderIds
      : [for (final id in row['snapshotLadder']! as List) id! as String];
  final snapshot = (row['snapshot']! as Map).cast<String, Object?>();
  final envelope = _snapshotEnvelope(
    sessionId: engine.session!.sessionId,
    messageId: 'echo-$caseIndex',
    sentAt: _stamp(
      _base.add(Duration(milliseconds: snapshot['sentAtMs']! as int)),
    ),
    currentExerciseIndex: snapshotLadderIds.indexOf(
      snapshot['positionSlot']! as String,
    ),
    exercises: _ladder(snapshotLadderIds),
  );

  expect(
    await engine.applyMessage(envelope),
    isTrue,
    reason: 'fixture: the snapshot applies (newest stamp so far)',
  );
  expect(
    engine.currentExercise?['sessionExerciseId'],
    row['expect'],
    reason: row['name'] as String,
  );
}

void _contractScenarios(WatchSessionStore Function({String? name}) newStore) {
  final cases = _contractCases();

  test('S-31715 both stacks read the same table: the literal count holds', () {
    expect(cases.length, 11);
  });

  for (var index = 0; index < cases.length; index++) {
    final row = cases[index];
    test(
      '${row['name']} (case $index of the contract table)',
      () async {
        await _runContractCase(row, index, newStore: newStore);
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );
  }
}

void main() {
  group('S-31701..S-31709, S-31715 the contract table (Mock)', () {
    _contractScenarios(({String? name}) => InMemoryWatchSessionStore());
  });

  group('S-31701..S-31709, S-31715 the contract table (Hive)', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('wear_pos_echo_');
      Hive.init(tempDir.path);
    });

    tearDown(() async {
      await Hive.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    _contractScenarios(
      ({String? name}) =>
          HiveWatchSessionStore(name: name ?? 'wear_pos_echo_store'),
    );
  });

  group('S-31710 the echo carries the snapshot\'s news too', () {
    test('S-31710 a held echo still stores the phone entry and adopts the '
        'rest timer', () async {
      final clock = _Clock(_base);
      final engine = _engine(InMemoryWatchSessionStore(), clock.call);
      await engine.restore();
      await engine.createSession(
        modality: 'isometric_stretching',
        exercises: _ladder(['sx-a', 'sx-b', 'sx-c']),
      );

      clock.now = _base;
      expect(await engine.selectExercise('sx-b'), isNotNull);

      final applied = await engine.applyMessage(
        _snapshotEnvelope(
          sessionId: engine.session!.sessionId,
          messageId: 'echo-31710',
          sentAt: _stamp(_base.add(const Duration(milliseconds: 1000))),
          currentExerciseIndex: 0,
          exercises: _ladder(['sx-a', 'sx-b', 'sx-c']),
          entries: [
            _carriedSet(
              entryId: 'e-unusual-77031',
              slotId: 'sx-c',
              reps: 3,
              loadKg: 77.5,
              loggedAt: '2026-02-02T02:02:02Z',
            ),
          ],
          timers: {
            'rest': {
              'kind': 'rest',
              'state': 'running',
              'startedAt': _stamp(_base.add(const Duration(seconds: 1))),
              'accumulatedPauseMs': 0,
            },
          },
        ),
      );

      expect(applied, isTrue, reason: 'fixture: the echo applies');
      expect(
        engine.currentExercise?['sessionExerciseId'],
        'sx-b',
        reason: 'the position is held against the echo',
      );
      expect(
        [for (final entry in engine.entries) entry.entryId],
        ['e-unusual-77031'],
        reason: 'the phone\'s set on slot c is stored',
      );
      final rest = engine.timerFor(WatchTimerKind.rest);
      expect(rest?.state, WatchTimerState.running);
      expect(
        engine.timerRows(WatchTimerKind.rest).last.recordId,
        rest?.recordId,
        reason: 'the adopted rest is the newest rest row',
      );
    }, timeout: const Timeout(Duration(seconds: 60)));
  });

  group('S-31711 the owner\'s chain, from the hold log to the hold start', () {
    test(
      'S-31711 a hold logged on a, the move to b, the echo, then the next hold '
      'logged names sx-b',
      () async {
        final clock = _Clock(_base);
        final emitted = <Map<String, Object?>>[];
        final engine = _engine(
          InMemoryWatchSessionStore(),
          clock.call,
          onEmit: emitted.add,
        );
        var ids = 0;
        final surface = WatchLoggingState(
          engine: engine,
          clock: clock.call,
          idFactory: () => 'obs-31711-${ids++}',
        );

        await engine.restore();
        await engine.createSession(
          modality: 'isometric_stretching',
          exercises: _ladder(['sx-a', 'sx-b', 'sx-c']),
        );

        // The hold run on a (the Apple surface's `startWork`): the wrist's own
        // hold timer, named for the slot it is on.
        await engine.startTimer(WatchTimerKind.hold, sessionExerciseId: 'sx-a');
        clock.now = _base.add(const Duration(seconds: 31));
        surface.adjust(WatchMetricKey.duration, 31);
        await surface.log();

        // The wrist moves to b; the snapshot was sent before the move.
        await engine.selectExercise('sx-b');
        expect(
          await engine.applyMessage(
            _snapshotEnvelope(
              sessionId: engine.session!.sessionId,
              messageId: 'echo-31711',
              sentAt: _stamp(_base.add(const Duration(seconds: 30))),
              currentExerciseIndex: 0,
              exercises: _ladder(['sx-a', 'sx-b', 'sx-c']),
            ),
          ),
          isTrue,
        );
        expect(
          engine.currentExercise?['sessionExerciseId'],
          'sx-b',
          reason: 'the echo of a is held',
        );

        // The Wear wrist has no work clock to start: what the echo would have
        // mis-named is the NEXT hold it logs, which goes to the engine's current
        // exercise. The surface shows b, and the logged hold names b on the
        // stored entry and on the wire.
        expect(surface.exerciseName, 'sx-b');
        surface.adjust(WatchMetricKey.duration, 33);
        final logged = await surface.log();
        expect(logged.payload['sessionExerciseId'], 'sx-b');
        expect(
          engine.entries.last.payload['sessionExerciseId'],
          'sx-b',
          reason: 'the hold lands on b, not on the exercise the echo named',
        );
        final frame = emitted.lastWhere(
          (envelope) => envelope['type'] == 'observations_up',
        );
        final events = (frame['payload']! as Map)['events']! as List;
        expect(
          (events.last as Map)['sessionExerciseId'],
          'sx-b',
          reason: 'and the wire carries it',
        );
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );
  });

  group('S-31712 a phone lifecycle move is never held', () {
    test('S-31712 an exercise_advanced naming a lands 1000 ms after the wrist '
        'moved a→b and moves the wrist to a', () async {
      final clock = _Clock(_base);
      final engine = _engine(InMemoryWatchSessionStore(), clock.call);
      await engine.restore();
      await engine.createSession(
        modality: 'isometric_stretching',
        exercises: _ladder(['sx-a', 'sx-b', 'sx-c']),
      );

      clock.now = _base;
      expect(await engine.selectExercise('sx-b'), isNotNull);

      expect(
        await engine.applyMessage(
          _lifecycleEnvelope(
            sessionId: engine.session!.sessionId,
            messageId: 'msg-life-31712',
            sentAt: _stamp(_base.add(const Duration(milliseconds: 1000))),
            exerciseIndex: 0,
          ),
        ),
        isTrue,
      );
      expect(
        engine.currentExercise?['sessionExerciseId'],
        'sx-a',
        reason: 'a real phone move is never held',
      );
    }, timeout: const Timeout(Duration(seconds: 60)));
  });

  group('S-31713 a relaunch forgets the moves (the known limit)', () {
    test('S-31713 after restore the echo of a applies and moves the wrist to '
        'a', () async {
      final clock = _Clock(_base);
      final store = InMemoryWatchSessionStore();
      final first = _engine(store, clock.call);
      await first.restore();
      await first.createSession(
        modality: 'isometric_stretching',
        exercises: _ladder(['sx-a', 'sx-b', 'sx-c']),
      );
      clock.now = _base;
      expect(await first.selectExercise('sx-b'), isNotNull);

      final relaunched = _engine(store, clock.call);
      await relaunched.restore();
      expect(
        relaunched.currentExercise?['sessionExerciseId'],
        'sx-b',
        reason: 'fixture: the relaunch reads the position back',
      );

      expect(
        await relaunched.applyMessage(
          _snapshotEnvelope(
            sessionId: relaunched.session!.sessionId,
            messageId: 'echo-31713',
            sentAt: _stamp(_base.add(const Duration(milliseconds: 1000))),
            currentExerciseIndex: 0,
            exercises: _ladder(['sx-a', 'sx-b', 'sx-c']),
          ),
        ),
        isTrue,
      );
      expect(
        relaunched.currentExercise?['sessionExerciseId'],
        'sx-a',
        reason: 'the moves are in memory only (D-31703): the echo applies',
      );
    }, timeout: const Timeout(Duration(seconds: 60)));
  });

  group('S-31714 the diagnostics note', () {
    test('S-31714 the held echo of S-31701 writes exactly one position_kept '
        'with the slot ids and no exercise name', () async {
      final clock = _Clock(_base);
      final log = DiagnosticsLog(
        storage: InMemoryDiagnosticsStorage(),
        clock: () => _base,
      );
      final engine = _engine(
        InMemoryWatchSessionStore(),
        clock.call,
        diagnostics: log,
      );
      await engine.restore();
      await engine.createSession(
        modality: 'isometric_stretching',
        exercises: _ladder([
          'sx-a',
          'sx-b',
          'sx-c',
        ], name: (id) => 'Alfa $id Plank'),
      );

      clock.now = _base;
      expect(await engine.selectExercise('sx-b'), isNotNull);
      expect(
        await engine.applyMessage(
          _snapshotEnvelope(
            sessionId: engine.session!.sessionId,
            messageId: 'echo-31714',
            sentAt: _stamp(_base.add(const Duration(milliseconds: 1000))),
            currentExerciseIndex: 0,
            exercises: _ladder(['sx-a', 'sx-b', 'sx-c']),
          ),
        ),
        isTrue,
      );

      final notes = [
        for (final event in log.events())
          if (event.kind == 'position_kept') event,
      ];
      expect(notes, hasLength(1));
      expect(notes.single.session, engine.session!.sessionId);
      expect(notes.single.detail, 'kept=sx-b echo=sx-a');
      expect(log.shareText(), contains('position_kept'));
      expect(log.shareText(), isNot(contains('Alfa')));
      expect(log.shareText(), isNot(contains('Plank')));
    }, timeout: const Timeout(Duration(seconds: 60)));

    test(
      'S-31714 the snapshot of S-31708, no wrist move, writes none',
      () async {
        final clock = _Clock(_base);
        final log = DiagnosticsLog(
          storage: InMemoryDiagnosticsStorage(),
          clock: () => _base,
        );
        final engine = _engine(
          InMemoryWatchSessionStore(),
          clock.call,
          diagnostics: log,
        );
        await engine.restore();
        await engine.createSession(
          modality: 'isometric_stretching',
          exercises: _ladder(['sx-a', 'sx-b', 'sx-c']),
        );

        expect(
          await engine.applyMessage(
            _snapshotEnvelope(
              sessionId: engine.session!.sessionId,
              messageId: 'echo-31708',
              sentAt: _stamp(_base.add(const Duration(milliseconds: 1000))),
              currentExerciseIndex: 1,
              exercises: _ladder(['sx-a', 'sx-b', 'sx-c']),
            ),
          ),
          isTrue,
        );
        expect([
          for (final event in log.events())
            if (event.kind == 'position_kept') event,
        ], isEmpty);
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test('S-31714 a snapshot that has caught up with the wrist writes no '
        'position_kept note', () async {
      final clock = _Clock(_base);
      final log = DiagnosticsLog(
        storage: InMemoryDiagnosticsStorage(),
        clock: () => _base,
      );
      final engine = _engine(
        InMemoryWatchSessionStore(),
        clock.call,
        diagnostics: log,
      );
      await engine.restore();
      await engine.createSession(
        modality: 'isometric_stretching',
        exercises: _ladder(['sx-a', 'sx-b', 'sx-c']),
      );

      // The wrist goes out and back: a→b at 0, b→a at 3000. The snapshot
      // then names sx-a — the slot the wrist is already on, it has caught
      // up — and the memory still holds the leave of a (at 0). Nothing is
      // held, so no note is written.
      clock.now = _base;
      expect(await engine.selectExercise('sx-b'), isNotNull);
      clock.now = _base.add(const Duration(milliseconds: 3000));
      expect(await engine.selectExercise('sx-a'), isNotNull);

      expect(
        await engine.applyMessage(
          _snapshotEnvelope(
            sessionId: engine.session!.sessionId,
            messageId: 'echo-31714-caught-up',
            sentAt: _stamp(_base.add(const Duration(milliseconds: 4000))),
            currentExerciseIndex: 0,
            exercises: _ladder(['sx-a', 'sx-b', 'sx-c']),
          ),
        ),
        isTrue,
      );
      expect(
        engine.currentExercise?['sessionExerciseId'],
        'sx-a',
        reason: 'the snapshot names the slot the wrist is on: nothing held',
      );
      expect([
        for (final event in log.events())
          if (event.kind == 'position_kept') event,
      ], isEmpty);
    }, timeout: const Timeout(Duration(seconds: 60)));
  });

  group('S-31703 the 8-move memory', () {
    test('S-31703 the 9th move evicts the first, so an echo of the slot it '
        'left applies', () async {
      final clock = _Clock(_base);
      final engine = _engine(InMemoryWatchSessionStore(), clock.call);
      await engine.restore();
      await engine.createSession(
        modality: 'isometric_stretching',
        exercises: _ladder(['sx-a', 'sx-b', 'sx-c']),
      );

      // Move 1 leaves a; eight more ping-pong moves follow, each 100 ms apart,
      // so the 9th move pushes move 1 out of the memory.
      clock.now = _base;
      expect(await engine.selectExercise('sx-b'), isNotNull);
      var current = 'sx-b';
      var other = 'sx-c';
      for (var i = 1; i <= 8; i++) {
        clock.now = _base.add(Duration(milliseconds: 100 * i));
        expect(await engine.selectExercise(other), isNotNull);
        final previous = current;
        current = other;
        other = previous;
      }
      expect(current, 'sx-b', reason: 'fixture: the wrist is back on b');

      expect(
        await engine.applyMessage(
          _snapshotEnvelope(
            sessionId: engine.session!.sessionId,
            messageId: 'echo-evicted',
            sentAt: _stamp(_base.add(const Duration(milliseconds: 1000))),
            currentExerciseIndex: 0,
            exercises: _ladder(['sx-a', 'sx-b', 'sx-c']),
          ),
        ),
        isTrue,
      );
      expect(
        engine.currentExercise?['sessionExerciseId'],
        'sx-a',
        reason:
            'the move that left a is evicted, so the echo of a is the '
            'phone\'s own decision and applies',
      );
    }, timeout: const Timeout(Duration(seconds: 60)));
  });

  group('S-31717..S-31719 the move memory\'s edges', () {
    test('S-31717 eight moves are kept: an echo of the slot the first of '
        'them left is still held', () async {
      final clock = _Clock(_base);
      final engine = _engine(InMemoryWatchSessionStore(), clock.call);
      await engine.restore();
      await engine.createSession(
        modality: 'isometric_stretching',
        exercises: _ladder(['sx-a', 'sx-b', 'sx-c']),
      );

      // Exactly eight wrist moves: a→b at 0, then seven ping-pong moves,
      // 1000 ms apart. The memory keeps eight, so the first move's leave of
      // a is still remembered when the snapshot arrives.
      clock.now = _base;
      expect(await engine.selectExercise('sx-b'), isNotNull);
      const picks = ['sx-c', 'sx-b', 'sx-c', 'sx-b', 'sx-c', 'sx-b', 'sx-c'];
      for (var i = 0; i < picks.length; i++) {
        clock.now = _base.add(Duration(milliseconds: 1000 * (i + 1)));
        expect(
          await engine.selectExercise(picks[i]),
          isNotNull,
          reason: 'fixture: wrist move ${i + 2} to ${picks[i]}',
        );
      }
      expect(
        engine.currentExercise?['sessionExerciseId'],
        'sx-c',
        reason: 'fixture: the eighth move lands on c',
      );

      expect(
        await engine.applyMessage(
          _snapshotEnvelope(
            sessionId: engine.session!.sessionId,
            messageId: 'echo-31717',
            sentAt: _stamp(_base.add(const Duration(milliseconds: 8000))),
            currentExerciseIndex: 0,
            exercises: _ladder(['sx-a', 'sx-b', 'sx-c']),
          ),
        ),
        isTrue,
      );
      expect(
        engine.currentExercise?['sessionExerciseId'],
        'sx-c',
        reason: 'the leave of a is 8 moves old and still remembered: held',
      );
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('S-31718 a pick of the slot the wrist is already on records no '
        'move, so a later echo of that slot applies', () async {
      final clock = _Clock(_base);
      final engine = _engine(InMemoryWatchSessionStore(), clock.call);
      await engine.restore();
      await engine.createSession(
        modality: 'isometric_stretching',
        exercises: _ladder(['sx-a', 'sx-b', 'sx-c']),
      );

      // The wrist "picks" the slot it is already on: nothing is left, so
      // nothing is remembered.
      clock.now = _base;
      expect(await engine.selectExercise('sx-a'), isNotNull);
      expect(
        engine.currentExercise?['sessionExerciseId'],
        'sx-a',
        reason: 'fixture: the wrist stays on a',
      );

      // A phone lifecycle moves the wrist to c: a lifecycle is never a
      // wrist move, so the memory still holds nothing.
      expect(
        await engine.applyMessage(
          _lifecycleEnvelope(
            sessionId: engine.session!.sessionId,
            messageId: 'msg-life-31718',
            sentAt: _stamp(_base.add(const Duration(milliseconds: 500))),
            exerciseIndex: 2,
          ),
        ),
        isTrue,
      );
      expect(
        engine.currentExercise?['sessionExerciseId'],
        'sx-c',
        reason: 'fixture: the lifecycle moved the wrist to c',
      );

      // The snapshot names sx-a: the wrist never left a itself, so nothing
      // is held and the snapshot applies.
      expect(
        await engine.applyMessage(
          _snapshotEnvelope(
            sessionId: engine.session!.sessionId,
            messageId: 'echo-31718',
            sentAt: _stamp(_base.add(const Duration(milliseconds: 1000))),
            currentExerciseIndex: 0,
            exercises: _ladder(['sx-a', 'sx-b', 'sx-c']),
          ),
        ),
        isTrue,
      );
      expect(
        engine.currentExercise?['sessionExerciseId'],
        'sx-a',
        reason: 'a no-op pick is not a leave: the snapshot applies',
      );
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('S-31719a moves belong to their session: the previous session\'s '
        'memory does not leak into the next one', () async {
      final clock = _Clock(_base);
      final engine = _engine(InMemoryWatchSessionStore(), clock.call);
      await engine.restore();

      // Session X: the wrist moves a→b at 0, then the wrist itself ends X.
      await engine.createSession(
        modality: 'isometric_stretching',
        exercises: _ladder(['sx-a', 'sx-b', 'sx-c']),
      );
      clock.now = _base;
      expect(await engine.selectExercise('sx-b'), isNotNull);
      clock.now = _base.add(const Duration(milliseconds: 500));
      await engine.finishSession();

      // Session Y, same ladder, starts on a.
      final y = await engine.createSession(
        modality: 'isometric_stretching',
        exercises: _ladder(['sx-a', 'sx-b', 'sx-c']),
      );
      expect(y.currentExerciseIndex, 0, reason: 'fixture: Y starts on a');

      // A phone lifecycle moves the wrist in Y to b (applied; a lifecycle
      // is never a wrist move, so it is unrecorded).
      expect(
        await engine.applyMessage(
          _lifecycleEnvelope(
            sessionId: y.sessionId,
            messageId: 'msg-life-31719a',
            sentAt: _stamp(_base.add(const Duration(milliseconds: 800))),
            exerciseIndex: 1,
          ),
        ),
        isTrue,
      );
      expect(
        engine.currentExercise?['sessionExerciseId'],
        'sx-b',
        reason: 'fixture: the lifecycle moved the wrist in Y to b',
      );

      // A snapshot FOR Y names sx-a, sent 1000 ms after X's move — inside
      // X's window. X's memory must not leak into Y: the snapshot applies.
      expect(
        await engine.applyMessage(
          _snapshotEnvelope(
            sessionId: y.sessionId,
            messageId: 'echo-31719a',
            sentAt: _stamp(_base.add(const Duration(milliseconds: 1000))),
            currentExerciseIndex: 0,
            exercises: _ladder(['sx-a', 'sx-b', 'sx-c']),
          ),
        ),
        isTrue,
      );
      expect(
        engine.currentExercise?['sessionExerciseId'],
        'sx-a',
        reason: 'X\'s leave of a belongs to X, not to Y: the snapshot applies',
      );
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('S-31719b a new session\'s first wrist move drops the previous '
        'session\'s memory', () async {
      final clock = _Clock(_base);
      final engine = _engine(InMemoryWatchSessionStore(), clock.call);
      await engine.restore();

      // Session X: the wrist moves a→b at 0; the wrist itself ends X.
      await engine.createSession(
        modality: 'isometric_stretching',
        exercises: _ladder(['sx-a', 'sx-b', 'sx-c']),
      );
      clock.now = _base;
      expect(await engine.selectExercise('sx-b'), isNotNull);
      clock.now = _base.add(const Duration(milliseconds: 200));
      await engine.finishSession();

      // Session Y starts at X's instant + 500.
      clock.now = _base.add(const Duration(milliseconds: 500));
      final y = await engine.createSession(
        modality: 'isometric_stretching',
        exercises: _ladder(['sx-a', 'sx-b', 'sx-c']),
      );

      // A phone lifecycle moves the wrist in Y to b (applied; unrecorded).
      expect(
        await engine.applyMessage(
          _lifecycleEnvelope(
            sessionId: y.sessionId,
            messageId: 'msg-life-31719b',
            sentAt: _stamp(_base.add(const Duration(milliseconds: 1000))),
            exerciseIndex: 1,
          ),
        ),
        isTrue,
      );
      expect(
        engine.currentExercise?['sessionExerciseId'],
        'sx-b',
        reason: 'fixture: the lifecycle moved the wrist in Y to b',
      );

      // The wrist itself moves b→c at +2000: the first wrist move in Y,
      // which must drop X's memory and remember only Y's own leave of b.
      clock.now = _base.add(const Duration(milliseconds: 2000));
      expect(await engine.selectExercise('sx-c'), isNotNull);

      // A snapshot for Y names sx-a, sent at +3000: Y never left a itself,
      // so the snapshot applies.
      expect(
        await engine.applyMessage(
          _snapshotEnvelope(
            sessionId: y.sessionId,
            messageId: 'echo-31719b',
            sentAt: _stamp(_base.add(const Duration(milliseconds: 3000))),
            currentExerciseIndex: 0,
            exercises: _ladder(['sx-a', 'sx-b', 'sx-c']),
          ),
        ),
        isTrue,
      );
      expect(
        engine.currentExercise?['sessionExerciseId'],
        'sx-a',
        reason: 'X\'s leave of a was dropped at Y\'s first wrist move',
      );
    }, timeout: const Timeout(Duration(seconds: 60)));
  });
}
