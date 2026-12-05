// The plans the phone sends down, what a relaunch restores from them, and the
// two ways a plan starts (plan 313, D-31303..D-31307).
//
// Scenario mapping:
//   S-31301 applyPlannedDown: newest row wins, an older stamp is dropped, an
//           equal stamp with a changed list applies, an empty list replaces,
//           a nonconformant plan is refused; a relaunch holds the same plans
//   S-31302 the same plans delivered again store one row (the dedupe), a
//           changed list stores another, and a relaunch holds the newest row
//   S-31303 startablePlannedSessions: the wrist's own day, a routine the wrist
//           holds, date-then-name-then-id order, and an unmodifiable list
//   S-31304 startPlanned of a routine plan: one session_started report, after
//           the frames the start itself emitted, carrying the plan and routine
//   S-31305 startPlanned of a free plan: an empty session, a report without a
//           routineTemplateId key
//   S-31306 the refused rule's arms: a live session with exercises refuses, an
//           empty live session is filled in place and reported, an unknown plan
//           throws
//   S-31307 the orchestrator routes planned_down to the paths
//   S-31308 the emitter's own rules: a nonconformant report throws, an omitted
//           id has no key
//
// Plain `test()` throughout. Every scenario runs under the in-memory store and
// under Hive in a temp directory; a relaunch closes and reopens the Hive boxes
// by the same name.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:omnitrain/core/sync_protocol/message_validator.dart';
import 'package:omnitrain/core/sync_protocol/wire_timestamps.dart';
import 'package:omnitrain/watch/session/hive_watch_session_store.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/session/watch_session_store.dart';
import 'package:omnitrain/watch/start/watch_planned_catalog.dart';
import 'package:omnitrain/watch/start/watch_session_start_paths.dart';
import 'package:omnitrain/watch/start/watch_sync_orchestrator.dart';

const String _protocolRoot = 'watch/sync_protocol';

/// The wrist's clock: a LOCAL 10:00 converted, so `toLocal()` lands on local
/// 10:00 of 2026-11-23 on every machine (the plans below are built from LOCAL
/// `DateTime`s, and the day filter reads the wrist's own local calendar).
final DateTime _now = DateTime(2026, 11, 23, 10).toUtc();

/// Local calendar days the fixture plans are scheduled in.
final DateTime _today = DateTime(2026, 11, 23);
final DateTime _yesterdayLate = DateTime(2026, 11, 22, 23, 59, 59, 999);
final DateTime _tomorrow = DateTime(2026, 11, 24);
final DateTime _at0800 = DateTime(2026, 11, 23, 8);
final DateTime _at0900 = DateTime(2026, 11, 23, 9);
final DateTime _lateToday = DateTime(2026, 11, 23, 23, 59, 59, 999);

/// Deterministic clock: nothing asserted here reads `DateTime.now()`.
class _Clock {
  _Clock(this.now);

  DateTime now;

  DateTime call() => now;
}

/// The shared schemas, keyed the way `$ref` addresses them
/// (`test/wear_exercise_list_wiring_test.dart` `_validator`).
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

Map<String, Object?> _asObject(Object? value) =>
    (value as Map).cast<String, Object?>();

/// The shared schemas with one mutation of the test's own: the
/// `session_started` report may not name a `plannedSessionId` longer than one
/// character. Every other message validates exactly as the real schemas do, so
/// the same validator still accepts a `planned_down` that names long ids — the
/// engine and the paths it is built on just refuse to REPORT such a start.
SyncProtocolValidator _strictValidator() {
  final root = Directory('${Directory.current.path}/$_protocolRoot/schemas');
  final schemas = <String, Object?>{
    for (final file in root.listSync(recursive: true).whereType<File>())
      if (file.path.endsWith('.json'))
        file.path.substring(root.path.length + 1).replaceAll(r'\', '/'): jsonDecode(
          file.readAsStringSync(),
        ),
  };
  final started = _asObject(schemas['messages/session_started.schema.json']);
  final branch =
      ((started['allOf'] as List)[1] as Map)['properties']['payload'];
  final payloadProps = _asObject(branch['properties']);
  _asObject(payloadProps['plannedSessionId'])['maxLength'] = 1;
  return SyncProtocolValidator(schemas);
}

/// One catalog exercise of the fixtures: `r1`, `r2` — every one loggable as
/// sets/reps/load (`test/wear_exercise_list_wiring_test.dart` `_exercise`).
Map<String, Object?> _exercise(String exerciseId, String name) =>
    <String, Object?>{
      'exerciseId': exerciseId,
      'name': name,
      'capabilities': <String>['sets', 'reps', 'load'],
    };

/// The routines catalog of the wiring test (S-31211): one routine whose single
/// effort is on `r2`, and a fallback list that names `r1` and `r2`. Copied, not
/// invented: the protocol refuses a `routines_down` that does not list every
/// exercise its routines reference.
Map<String, Object?> _routinesDown() => <String, Object?>{
  'protocolVersion': 1,
  'messageId': 'msg-routines-p2b2',
  'type': 'routines_down',
  'origin': 'phone',
  'sentAt': '2026-01-05T09:00:00Z',
  'payload': <String, Object?>{
    'generatedAt': '2026-01-05T09:00:00Z',
    'routines': <Object?>[
      <String, Object?>{
        'routineId': 'routine-runners',
        'name': 'Runners',
        'updatedAt': '2026-01-05T09:00:00Z',
        'segments': <Object?>[
          <String, Object?>{
            'segmentId': 'seg-runners',
            'name': 'Main',
            'efforts': <Object?>[
              <String, Object?>{
                'effortId': 'eff-r2',
                'exerciseId': 'r2',
                'exerciseName': 'Runner Two',
                'effortKind': 'set',
                'capabilities': <String>['sets', 'reps', 'load'],
                'targets': <String, Object?>{'sets': 3, 'reps': 5},
              },
            ],
          },
        ],
      },
    ],
    'fallbackExercises': <Object?>[
      _exercise('r1', 'Runner One'),
      _exercise('r2', 'Runner Two'),
    ],
  },
};

/// One `planned_down` envelope: one frame, never batched
/// (`watch/sync_protocol/schemas/messages/planned_down.schema.json`).
Map<String, Object?> _plannedEnvelope({
  required String generatedAt,
  required List<Map<String, Object?>> plans,
}) => <String, Object?>{
  'protocolVersion': 1,
  'messageId': 'msg-planned-$generatedAt',
  'type': 'planned_down',
  'origin': 'phone',
  'sentAt': generatedAt,
  'payload': <String, Object?>{'generatedAt': generatedAt, 'plans': plans},
};

/// One plan of the payload: the five required keys, and the optionals only
/// when given (a free plan carries no `routineTemplateId` key at all).
Map<String, Object?> _plan(
  String id,
  String name,
  DateTime scheduledLocal, {
  String? routineTemplateId,
  String? modality,
}) => <String, Object?>{
  'plannedSessionId': id,
  'name': name,
  // LOCAL milliseconds: the wrist compares them against its own local day.
  'scheduledDateMs': scheduledLocal.millisecondsSinceEpoch,
  'createdAtMs': 1,
  'updatedAtMs': 1,
  'routineTemplateId': ?routineTemplateId,
  'modality': ?modality,
};

List<String> _ids(List<WatchPlannedSession> plans) => [
  for (final plan in plans) plan.plannedSessionId,
];

List<Map<String, Object?>> _framesOf(
  List<Map<String, Object?>> frames,
  String type,
) => [
  for (final frame in frames)
    if (frame['type'] == type) frame,
];

/// How the two groups build a store, remembered per scenario so a relaunch can
/// come back to the same storage: a Hive store is closed and opened again by
/// the same name; anything else (the in-memory store) is the same instance.
class _Env {
  _Env(this.newStore);

  final WatchSessionStore Function({String? name}) newStore;
  String? lastName;
  WatchSessionStore? _lastStore;

  WatchSessionStore store({String? name}) {
    lastName = name ?? lastName ?? 'watch_session_planned';
    return _lastStore = newStore(name: lastName);
  }

  Future<WatchSessionStore> storeAgain() async {
    final last = _lastStore;
    if (last is HiveWatchSessionStore) {
      await Hive.close();
      return _lastStore = newStore(name: lastName);
    }
    return last!;
  }
}

/// One watch: a fixed clock, a store, the emitted frames, and the engine and
/// paths built over them. A relaunch returns a fresh engine and paths over the
/// same storage — not a hand-over.
class _Harness {
  _Harness(
    _Env env, {
    String? name,
    SyncProtocolValidator Function()? validator,
  }) : this._(
         env,
         _Clock(_now),
         env.store(name: name),
         validator ?? _validator,
       );

  _Harness._(this.env, this.clock, this.store, this.validator);

  final _Env env;
  final _Clock clock;
  final WatchSessionStore store;
  final SyncProtocolValidator Function() validator;
  final List<Map<String, Object?>> frames = [];
  int _ids = 0;

  WatchSessionEngine newEngine() => WatchSessionEngine(
    store,
    onEmit: frames.add,
    validator: validator(),
    clock: clock.call,
    idFactory: () => 'rec-${++_ids}',
    sessionIdFactory: () => 's-1',
  );

  WatchSessionStartPaths newPaths(WatchSessionEngine engine) =>
      WatchSessionStartPaths(
        engine: engine,
        store: store,
        validator: validator(),
        clock: clock.call,
        idFactory: () => 'cat-${++_ids}',
      );

  /// A fresh engine and paths over the same storage — a relaunch, not a
  /// hand-over. On Hive the boxes are closed and reopened by the same name.
  Future<_Harness> relaunch() async =>
      _Harness._(env, clock, await env.storeAgain(), validator);
}

/// A radio that reaches no one: the orchestrator test needs only the routing
/// (`test/wear_exercise_list_wiring_test.dart` `_NoRadio`).
class _NoRadio implements WatchSyncTransport {
  @override
  bool get isPhoneReachable => false;

  @override
  Future<void> requestRoutines({DateTime? since}) async {}

  @override
  Future<void> requestSnapshot() async {}

  @override
  Future<void> send(Map<String, Object?> envelope) async {}
}

void _scenarios(WatchSessionStore Function({String? name}) newStore) {
  test(
    'S-31301 applyPlannedDown keeps the newest row and a relaunch holds the same plans',
    () async {
      final harness = _Harness(_Env(newStore));
      final paths = harness.newPaths(harness.newEngine());
      final at0900 = utcIso(DateTime.utc(2026, 11, 23, 9));
      final oneplan = [_plan('p-1', 'Morning Run', _at0800)];

      // (a) one plan applies and is startable; a second watch over the same
      // storage restores it.
      final first = await paths.applyPlannedDown(
        _plannedEnvelope(generatedAt: at0900, plans: oneplan),
      );
      expect(first.decision.accepted, isTrue);
      expect(first.applied, isTrue);
      expect(_ids(paths.startablePlannedSessions), ['p-1']);

      final relaunched = await harness.relaunch();
      final relaunchedPaths = relaunched.newPaths(relaunched.newEngine());
      await relaunchedPaths.restore();
      expect(_ids(relaunchedPaths.startablePlannedSessions), ['p-1']);

      // (b) an older view of the plans is understood and dropped.
      final older = await relaunchedPaths.applyPlannedDown(
        _plannedEnvelope(
          generatedAt: utcIso(DateTime.utc(2026, 11, 23, 8)),
          plans: oneplan,
        ),
      );
      expect(older.decision.accepted, isTrue);
      expect(older.applied, isFalse);
      expect(_ids(relaunchedPaths.startablePlannedSessions), ['p-1']);

      // (c) an EQUAL stamp with a changed list is applied: the same view is
      // not older, and the change is the truth now.
      final equal = await relaunchedPaths.applyPlannedDown(
        _plannedEnvelope(
          generatedAt: at0900,
          plans: [_plan('p-1', 'Renamed Run', _at0800)],
        ),
      );
      expect(equal.applied, isTrue);
      final startable = relaunchedPaths.startablePlannedSessions;
      expect(
        startable.singleWhere((plan) => plan.plannedSessionId == 'p-1').name,
        'Renamed Run',
      );

      // (d) an empty list replaces a non-empty one: a plan the phone started
      // disappears at the next sync.
      final emptied = await relaunchedPaths.applyPlannedDown(
        _plannedEnvelope(
          generatedAt: utcIso(DateTime.utc(2026, 11, 23, 10)),
          plans: const [],
        ),
      );
      expect(emptied.applied, isTrue);
      expect(relaunchedPaths.startablePlannedSessions, isEmpty);

      // (e) a plan with an empty name is refused by the protocol; the held
      // plans stay. Refill first, so the "stay" is visible over something.
      final refill = await relaunchedPaths.applyPlannedDown(
        _plannedEnvelope(
          generatedAt: utcIso(DateTime.utc(2026, 11, 23, 11)),
          plans: oneplan,
        ),
      );
      expect(refill.applied, isTrue);

      final refused = await relaunchedPaths.applyPlannedDown(
        _plannedEnvelope(
          generatedAt: utcIso(DateTime.utc(2026, 11, 23, 12)),
          plans: [_plan('p-1', '', _at0800)],
        ),
      );
      expect(refused.decision.accepted, isFalse);
      expect(refused.applied, isFalse);
      final held = relaunchedPaths.startablePlannedSessions;
      expect(_ids(held), ['p-1']);
      expect(held.single.name, 'Morning Run');
    },
  );

  test(
    'S-31302 the same plans delivered again store one row; a changed list stores another',
    () async {
      final harness = _Harness(_Env(newStore));
      final paths = harness.newPaths(harness.newEngine());
      final oneplan = [_plan('p-1', 'Morning Run', _at0800)];

      for (var i = 0; i < 3; i++) {
        final result = await paths.applyPlannedDown(
          _plannedEnvelope(
            generatedAt: utcIso(DateTime.utc(2026, 11, 23, 9, i)),
            plans: oneplan,
          ),
        );
        expect(result.applied, isTrue);
      }
      expect((await harness.store.readAll()).plannedCatalogs, hasLength(1));

      final changed = await paths.applyPlannedDown(
        _plannedEnvelope(
          generatedAt: utcIso(DateTime.utc(2026, 11, 23, 9, 3)),
          plans: [_plan('p-1', 'Evening Run', _at0800)],
        ),
      );
      expect(changed.applied, isTrue);
      expect((await harness.store.readAll()).plannedCatalogs, hasLength(2));

      final relaunched = await harness.relaunch();
      final relaunchedPaths = relaunched.newPaths(relaunched.newEngine());
      await relaunchedPaths.restore();
      final startable = relaunchedPaths.startablePlannedSessions;
      expect(_ids(startable), ['p-1']);
      expect(startable.single.name, 'Evening Run');
    },
  );

  test(
    'S-31303 startablePlannedSessions keeps the wrist\'s own day, a held routine, and orders by date, name, id',
    () async {
      final harness = _Harness(_Env(newStore));
      final paths = harness.newPaths(harness.newEngine());

      // `routine-runners` must be held before a plan naming it can start.
      final routines = await paths.applyRoutinesDown(_routinesDown());
      expect(routines.applied, isTrue);

      final applied = await paths.applyPlannedDown(
        _plannedEnvelope(
          generatedAt: utcIso(DateTime.utc(2026, 11, 23, 9)),
          plans: [
            _plan('p-yest', 'Yesterday', _yesterdayLate),
            _plan('p-mid', 'Mid', _today, routineTemplateId: 'routine-runners'),
            _plan('p-b', 'Zeta', _at0800),
            _plan('p-a', 'Alpha', _at0800),
            _plan('p-2', 'Twin', _at0800),
            _plan('p-1', 'Twin', _at0800),
            _plan('p-late', 'Late', _lateToday),
            _plan('p-tom', 'Tomorrow', _tomorrow),
            _plan('p-gone', 'Gone', _at0900, routineTemplateId: 'tpl-missing'),
          ],
        ),
      );
      expect(applied.applied, isTrue);

      // Date first, then name, then id: the four 08:00 plans come out Alpha,
      // Twin, Twin, Zeta; yesterday, tomorrow and the missing-routine plan
      // are absent.
      expect(_ids(paths.startablePlannedSessions), [
        'p-mid',
        'p-a',
        'p-1',
        'p-2',
        'p-b',
        'p-late',
      ]);

      // The list is the wrist's own view, not the caller's to edit.
      final startable = paths.startablePlannedSessions;
      expect(() => startable.add(startable.first), throwsUnsupportedError);
    },
  );

  test(
    'S-31304 starting a routine plan reports one session_started naming the plan and the routine',
    () async {
      final harness = _Harness(_Env(newStore));
      final engine = harness.newEngine();
      final paths = harness.newPaths(engine);

      await paths.applyRoutinesDown(_routinesDown());
      await paths.applyPlannedDown(
        _plannedEnvelope(
          generatedAt: utcIso(DateTime.utc(2026, 11, 23, 9)),
          plans: [
            _plan(
              'p-1',
              'Morning Run',
              _at0800,
              routineTemplateId: 'routine-runners',
            ),
          ],
        ),
      );

      final session = await paths.startPlanned('p-1');

      final reports = _framesOf(harness.frames, 'session_started');
      expect(reports, hasLength(1));
      final report = reports.single;
      expect(report['type'], 'session_started');
      expect(report['origin'], 'watch');
      expect(report['messageId'], 'msg-session-started-${session.sessionId}');
      expect(report['sessionId'], session.sessionId);
      final payload = _asObject(report['payload']);
      expect(payload['sessionId'], session.sessionId);
      expect(payload['at'], utcIso(_now));
      expect(payload['plannedSessionId'], 'p-1');
      expect(payload['routineTemplateId'], 'routine-runners');
      expect(_validator().validateEnvelope(report), isEmpty);

      // The routine's efforts are the session's slots.
      expect(
        [for (final slot in session.exercises) slot['exerciseId']],
        ['r2'],
      );

      // The report is the LAST frame: the start's own lifecycle and snapshot
      // came before it.
      expect(harness.frames.last, same(report));
    },
  );

  test(
    'S-31305 starting a free plan starts an empty session and reports without a routineTemplateId key',
    () async {
      final harness = _Harness(_Env(newStore));
      final paths = harness.newPaths(harness.newEngine());

      await paths.applyPlannedDown(
        _plannedEnvelope(
          generatedAt: utcIso(DateTime.utc(2026, 11, 23, 9)),
          plans: [_plan('p-2', 'Free Training', _at0800, modality: 'sports')],
        ),
      );

      final session = await paths.startPlanned('p-2');
      expect(session.exercises, isEmpty);

      final reports = _framesOf(harness.frames, 'session_started');
      expect(reports, hasLength(1));
      final payload = _asObject(reports.single['payload']);
      expect(payload['plannedSessionId'], 'p-2');
      // Absent, never null: the free plan's shape.
      expect(payload.containsKey('routineTemplateId'), isFalse);
    },
  );

  test(
    'S-31306a a session with exercises is live: startPlanned refuses both plans and reports nothing',
    () async {
      final harness = _Harness(_Env(newStore));
      final engine = harness.newEngine();
      final paths = harness.newPaths(engine);

      await paths.applyRoutinesDown(_routinesDown());
      await paths.applyPlannedDown(
        _plannedEnvelope(
          generatedAt: utcIso(DateTime.utc(2026, 11, 23, 9)),
          plans: [
            _plan(
              'p-1',
              'Morning Run',
              _at0800,
              routineTemplateId: 'routine-runners',
            ),
            _plan('p-2', 'Free Training', _at0800),
          ],
        ),
      );

      final live = await paths.startFromRoutine('routine-runners');
      expect(live.exercises, isNotEmpty);
      final framesBefore = harness.frames.length;
      final sessionsBefore = (await harness.store.readAll()).sessions.length;

      final routinePlanned = await paths.startPlanned('p-1');
      expect(routinePlanned.recordId, live.recordId);
      expect(harness.frames.length, framesBefore);
      expect((await harness.store.readAll()).sessions.length, sessionsBefore);

      final freePlanned = await paths.startPlanned('p-2');
      expect(freePlanned.recordId, live.recordId);
      expect(harness.frames.length, framesBefore);
      expect((await harness.store.readAll()).sessions.length, sessionsBefore);
    },
  );

  test(
    'S-31306b an empty live session is filled in place by a plan and reported once',
    () async {
      final harness = _Harness(_Env(newStore));
      final engine = harness.newEngine();
      final paths = harness.newPaths(engine);

      await paths.applyRoutinesDown(_routinesDown());
      await paths.applyPlannedDown(
        _plannedEnvelope(
          generatedAt: utcIso(DateTime.utc(2026, 11, 23, 9)),
          plans: [
            _plan(
              'p-1',
              'Morning Run',
              _at0800,
              routineTemplateId: 'routine-runners',
            ),
          ],
        ),
      );

      final empty = await paths.startFreeWorkout();
      expect(empty.exercises, isEmpty);
      expect(_framesOf(harness.frames, 'session_started'), isEmpty);

      final filled = await paths.startPlanned('p-1');
      expect(filled.sessionId, empty.sessionId);
      expect([for (final slot in filled.exercises) slot['exerciseId']], ['r2']);
      expect(_framesOf(harness.frames, 'session_started'), hasLength(1));
    },
  );

  test(
    'S-31306c starting a plan the wrist does not hold throws and emits nothing',
    () async {
      final harness = _Harness(_Env(newStore));
      final engine = harness.newEngine();
      final paths = harness.newPaths(engine);

      final framesBefore = harness.frames.length;
      await expectLater(paths.startPlanned('p-missing'), throwsStateError);
      expect(engine.session, isNull);
      expect(harness.frames.length, framesBefore);
    },
  );

  test('S-31307 the orchestrator routes planned_down to the paths', () async {
    final harness = _Harness(_Env(newStore));
    final engine = harness.newEngine();
    final paths = harness.newPaths(engine);
    final orchestrator = WatchSyncOrchestrator(
      transport: _NoRadio(),
      paths: paths,
      engine: engine,
    );

    final first = await orchestrator.receive(
      _plannedEnvelope(
        generatedAt: utcIso(DateTime.utc(2026, 11, 23, 9)),
        plans: [_plan('p-1', 'Morning Run', _at0800)],
      ),
    );
    expect(first, isTrue);
    expect(_ids(paths.startablePlannedSessions), ['p-1']);

    final older = await orchestrator.receive(
      _plannedEnvelope(
        generatedAt: utcIso(DateTime.utc(2026, 11, 23, 8)),
        plans: [_plan('p-1', 'Morning Run', _at0800)],
      ),
    );
    expect(older, isFalse);
  });

  test(
    'S-31308 the emitter refuses a nonconformant report and omits an absent id',
    () async {
      final harness = _Harness(_Env(newStore));
      final engine = harness.newEngine();

      // An empty session id cannot conform: nothing is emitted.
      expect(
        () => engine.emitSessionStarted(sessionId: '', at: _now),
        throwsA(isA<WatchEmissionRejected>()),
      );
      expect(harness.frames, isEmpty);

      // A conformant report without the optional ids carries no key for them.
      engine.emitSessionStarted(sessionId: 's-1', at: _now);
      final single = harness.frames.single;
      final singlePayload = _asObject(single['payload']);
      expect(singlePayload.keys.toSet(), {'sessionId', 'at'});
      expect(singlePayload['sessionId'], 's-1');
      expect(singlePayload['at'], utcIso(_now));

      // With both ids given the payload carries both.
      engine.emitSessionStarted(
        sessionId: 's-1',
        routineTemplateId: 'routine-runners',
        plannedSessionId: 'p-1',
        at: _now,
      );
      final bothPayload = _asObject(harness.frames[1]['payload']);
      expect(bothPayload.keys.toSet(), {
        'sessionId',
        'at',
        'routineTemplateId',
        'plannedSessionId',
      });
      expect(bothPayload['routineTemplateId'], 'routine-runners');
      expect(bothPayload['plannedSessionId'], 'p-1');
    },
  );

  test(
    'S-31309a the store holds a free plan without the optional keys and a plan with both ids with them',
    () async {
      final harness = _Harness(_Env(newStore));
      final paths = harness.newPaths(harness.newEngine());

      // (a) a plan with NEITHER optional id stores without either key: their
      // absence is the free plan's shape, never a null value.
      final free = await paths.applyPlannedDown(
        _plannedEnvelope(
          generatedAt: utcIso(DateTime.utc(2026, 11, 23, 9)),
          plans: [_plan('p-free', 'Free Training', _at0800)],
        ),
      );
      expect(free.applied, isTrue);

      Future<Map<String, Object?>> storedFreePlan() async =>
          (await harness.store.readAll()).plannedCatalogs
              .singleWhere((row) => row.plans.length == 1)
              .plans
              .single;

      final storedFree = await storedFreePlan();
      expect(storedFree.containsKey('routineTemplateId'), isFalse);
      expect(storedFree.containsKey('modality'), isFalse);
      expect(storedFree.keys.toSet(), {
        'plannedSessionId',
        'name',
        'scheduledDateMs',
        'createdAtMs',
        'updatedAtMs',
      });
      expect((await harness.store.readAll()).plannedCatalogs, hasLength(1));
      // (b) a plan WITH both ids stores with both keys.
      final both = await paths.applyPlannedDown(
        _plannedEnvelope(
          generatedAt: utcIso(DateTime.utc(2026, 11, 23, 10)),
          plans: [
            _plan('p-free', 'Free Training', _at0800),
            _plan(
              'p-both',
              'Morning Run',
              _at0800,
              routineTemplateId: 'routine-runners',
              modality: 'sports',
            ),
          ],
        ),
      );
      expect(both.applied, isTrue);

      final rowsAfter = (await harness.store.readAll()).plannedCatalogs;
      expect(rowsAfter, hasLength(2));
      final storedBoth = rowsAfter
          .singleWhere(
            (row) =>
                row.plans.any((plan) => plan['plannedSessionId'] == 'p-both'),
          )
          .plans
          .singleWhere((plan) => plan['plannedSessionId'] == 'p-both');
      expect(storedBoth.containsKey('routineTemplateId'), isTrue);
      expect(storedBoth.containsKey('modality'), isTrue);

      // (c) a relaunch reads the same shapes back out of the reopened store.
      final relaunched = await harness.relaunch();
      final relaunchedRows = (await relaunched.store.readAll()).plannedCatalogs;
      final relaunchedFree = relaunchedRows
          .singleWhere((row) => row.plans.length == 1)
          .plans
          .single;
      expect(relaunchedFree.containsKey('routineTemplateId'), isFalse);
      expect(relaunchedFree.containsKey('modality'), isFalse);
      expect(relaunchedFree.keys.toSet(), {
        'plannedSessionId',
        'name',
        'scheduledDateMs',
        'createdAtMs',
        'updatedAtMs',
      });
      final relaunchedBoth = relaunchedRows
          .singleWhere(
            (row) =>
                row.plans.any((plan) => plan['plannedSessionId'] == 'p-both'),
          )
          .plans
          .singleWhere((plan) => plan['plannedSessionId'] == 'p-both');
      expect(relaunchedBoth.containsKey('routineTemplateId'), isTrue);
      expect(relaunchedBoth.containsKey('modality'), isTrue);
    },
  );

  test(
    'S-31309b a session_started report the validator refuses does not stop a planned start',
    () async {
      // First, proof the strict validator really refuses: a report naming a
      // plan id longer than one character cannot conform, and nothing is
      // emitted. The probe engine is a separate one, on its own named store.
      final probe = _Harness(
        _Env(newStore),
        name: 'watch_session_probe',
        validator: _strictValidator,
      );
      expect(
        () => probe.newEngine().emitSessionStarted(
          sessionId: 's-1',
          plannedSessionId: 'p-long',
          at: _now,
        ),
        throwsA(isA<WatchEmissionRejected>()),
      );
      expect(probe.frames, isEmpty);

      // The start itself runs on the strict validator too, but its plans are
      // applied through paths whose validator still accepts a planned_down
      // that names long ids.
      final harness = _Harness(_Env(newStore), validator: _strictValidator);
      final engine = harness.newEngine();
      final paths = harness.newPaths(engine);

      final routines = await paths.applyRoutinesDown(_routinesDown());
      expect(routines.applied, isTrue);
      final applied = await paths.applyPlannedDown(
        _plannedEnvelope(
          generatedAt: utcIso(DateTime.utc(2026, 11, 23, 9)),
          plans: [
            _plan(
              'p-long',
              'Morning Run',
              _at0800,
              routineTemplateId: 'routine-runners',
            ),
          ],
        ),
      );
      expect(applied.applied, isTrue);

      // The start COMPLETES: the refused report is swallowed, not escaped.
      final session = await paths.startPlanned('p-long');
      expect(
        [for (final slot in session.exercises) slot['exerciseId']],
        ['r2'],
      );

      // No report went out; the frames hold the start's own lifecycle and the
      // snapshot only.
      expect(_framesOf(harness.frames, 'session_started'), isEmpty);
      expect(harness.frames, isNotEmpty);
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
      tempDir = await Directory.systemTemp.createTemp('wear_planned_');
      Hive.init(tempDir.path);
    });

    tearDown(() async {
      await Hive.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    _scenarios(
      ({String? name}) =>
          HiveWatchSessionStore(name: name ?? 'watch_session_planned'),
    );
  });
}
