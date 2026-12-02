// Watch session engine — kill-safe lifecycle, append-only storage, timer math.
//
// Plan: `docs/plans/2026-07-13-06-a1-watch-session-engine-plan.md`.
// Scenario mapping:
//   S-001 force-kill restores an in-progress session   → `S-001 ...`
//   S-002 reboot restores the session identically       → `S-002 ...`
//   S-003 phone unreachable, delivery exactly once      → `S-003 ...`
//   S-004 append-only enforcement at the storage API    → `S-004 ...`
//   S-005 unconfirmed data is never pruned              → `S-005 ...`
//   S-006 confirmed data may be pruned                  → `S-006 ...`
//   S-007 protocol fixture conformance                  → `S-007 ...`
//
// Process death is simulated the way the watch experiences it: a brand-new
// engine is constructed over the same storage and asked to restore. Nothing is
// handed across in memory, so anything the engine fails to persist is lost by
// construction.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:omnitrain/core/sync_protocol/message_validator.dart';
import 'package:omnitrain/core/sync_protocol/session_reconciler.dart';
import 'package:omnitrain/watch/session/hive_watch_session_store.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_records.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/session/watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_timer_math.dart';

import 'helpers/sync_protocol_harness.dart' show loadProtocolValidator;

const String _protocolRoot = 'watch/sync_protocol';

/// Deterministic clock: the engine reads time only through its injected clock,
/// which is what lets the tests assert wall-clock derivation instead of
/// counters.
class _Clock {
  _Clock(this.now);

  DateTime now;

  DateTime call() => now;

  void advance(Duration delta) => now = now.add(delta);
}

Map<String, Object?> _exercise(String slot) => {
  'sessionExerciseId': slot,
  'exerciseId': 'ex-$slot',
  'name': slot,
  'capabilities': ['reps', 'sets', 'load'],
};

/// A schema-conformant `set` observation, the way the watch's logging surfaces
/// (item 7) will hand it to the engine.
Map<String, Object?> _setEvent(
  _Clock clock, {
  required String entryId,
  String slot = 'sx-bench',
}) => {
  'entryId': entryId,
  'eventId': entryId,
  'kind': 'set',
  'loggedAt': _iso(clock.now),
  'sessionExerciseId': slot,
  'exerciseId': 'ex-$slot',
  'reps': 5,
  'loadKg': 80,
};

/// One entry as the wire spells a `set` — the shape a snapshot hands back for
/// an id the wrist no longer holds.
Map<String, Object?> _entry(
  String entryId, {
  int loadKg = 80,
  String loggedAt = '2026-07-13T06:00:00Z',
}) => {
  'entryId': entryId,
  'eventId': entryId,
  'kind': 'set',
  'loggedAt': loggedAt,
  'sessionExerciseId': 'sx-bench',
  'exerciseId': 'ex-sx-bench',
  'reps': 8,
  'loadKg': loadKg,
};

/// One `session_snapshot` from the phone, over the wrist's own session.
Map<String, Object?> _snapshot(
  String sessionId, {
  required String messageId,
  required int revision,
  required List<Map<String, Object?>> entries,
}) => {
  'protocolVersion': SyncProtocolValidator.protocolVersion,
  'messageId': messageId,
  'sessionId': sessionId,
  'type': 'session_snapshot',
  'origin': 'phone',
  'sentAt': '2026-07-13T06:30:00Z',
  'payload': <String, Object?>{
    'sessionId': sessionId,
    'revision': revision,
    'status': WatchSessionStatus.active,
    'currentExerciseIndex': 0,
    'exercises': [_exercise('sx-bench')],
    'entries': entries,
    'timers': <String, Object?>{},
  },
};

/// One `structure_change` from the phone, over the wrist's own session.
Map<String, Object?> _structureChange(
  String sessionId, {
  required String changeId,
  required List<Map<String, Object?>> changes,
}) => {
  'protocolVersion': SyncProtocolValidator.protocolVersion,
  'messageId': 'msg-$changeId',
  'sessionId': sessionId,
  'type': 'structure_change',
  'origin': 'phone',
  'sentAt': '2026-07-13T06:30:00Z',
  'payload': <String, Object?>{'changeId': changeId, 'changes': changes},
};

/// One `session_snapshot` for a session and a ladder of the caller's choosing —
/// the shape a snapshot for the phone's *own* session has, which is what makes
/// it the fixture S-77 needs.
Map<String, Object?> _snapshotOf(
  String sessionId, {
  required String messageId,
  String status = WatchSessionStatus.active,
  String sentAt = '2026-07-13T06:30:00Z',
  List<Map<String, Object?>>? exercises,
  List<Map<String, Object?>> entries = const <Map<String, Object?>>[],
  Map<String, Object?> timers = const <String, Object?>{},
}) => {
  'protocolVersion': SyncProtocolValidator.protocolVersion,
  'messageId': messageId,
  'sessionId': sessionId,
  'type': 'session_snapshot',
  'origin': 'phone',
  'sentAt': sentAt,
  'payload': <String, Object?>{
    'sessionId': sessionId,
    'revision': 0,
    'status': status,
    'currentExerciseIndex': 0,
    'exercises': exercises ?? [_exercise('sx-bench')],
    'entries': entries,
    'timers': timers,
  },
};

/// One `session_lifecycle` from the phone, naming the session it is about.
Map<String, Object?> _lifecycleOf(
  String sessionId, {
  required String messageId,
  required String state,
  int? exerciseIndex,
  String sentAt = '2026-07-13T06:30:00Z',
  String? at,
}) => {
  'protocolVersion': SyncProtocolValidator.protocolVersion,
  'messageId': messageId,
  'sessionId': sessionId,
  'type': 'session_lifecycle',
  'origin': 'phone',
  'sentAt': sentAt,
  'payload': <String, Object?>{
    'state': state,
    'at': at ?? sentAt,
    'exerciseIndex': ?exerciseIndex,
  },
};

/// One `timer_state` from the phone, naming the session it is about.
Map<String, Object?> _timerStateOf(
  String sessionId, {
  required String messageId,
  required Map<String, Object?> timers,
  String sentAt = '2026-07-13T06:30:00Z',
}) => {
  'protocolVersion': SyncProtocolValidator.protocolVersion,
  'messageId': messageId,
  'sessionId': sessionId,
  'type': 'timer_state',
  'origin': 'phone',
  'sentAt': sentAt,
  'payload': <String, Object?>{'timers': timers},
};

/// One `exercise_push` from the phone, naming the session it is about.
Map<String, Object?> _exercisePush(
  String sessionId, {
  required String messageId,
  required String slot,
}) => {
  'protocolVersion': SyncProtocolValidator.protocolVersion,
  'messageId': messageId,
  'sessionId': sessionId,
  'type': 'exercise_push',
  'origin': 'phone',
  'sentAt': '2026-07-13T06:30:00Z',
  'payload': <String, Object?>{
    'insertAtIndex': 1,
    'exercise': _exercise(slot),
  },
};

/// A running `rest` timer as the wire spells one: rest is a count-up, so it
/// carries no planned length (D-160).
Map<String, Object?> _runningRest(String startedAt) => {
  'kind': 'rest',
  'state': 'running',
  'startedAt': startedAt,
  'accumulatedPauseMs': 0,
};

/// The value the projection shows for one entry's field — what the wrist's
/// surfaces read, as opposed to the row that was appended.
Object? _shown(WatchSessionEngine engine, String entryId, String field) =>
    engine.entries.firstWhere((entry) => entry.entryId == entryId).payload[field];

String _iso(DateTime instant) =>
    '${instant.toUtc().toIso8601String().split('.').first}Z';

/// An active session holding one exercise and one logged set: the state every
/// rest-emission scenario starts from, so the rest has an entry to hang on.
Future<({WatchSessionEngine engine, String entryId})> _sessionWithOneSet(
  _Harness harness,
) async {
  final engine = await harness.runningEngine();
  await engine.createSession(modality: null, exercises: [_exercise('sx-bench')]);
  await engine.appendObservation(_setEvent(harness.clock, entryId: 'entry-1'));
  return (engine: engine, entryId: 'entry-1');
}

/// The `rest` events that have travelled, in the order they were emitted.
List<Map<String, Object?>> _emittedRests(_Harness harness) => [
  for (final event in _emittedObservations(harness))
    if (event['kind'] == WatchObservationKind.rest) event,
];

/// The kinds of the observation events that have travelled, in order. A
/// `rest` here is a rest the wrist ended and reported; a phone-authored one
/// never appears.
List<Object?> _emittedKinds(_Harness harness) => [
  for (final event in _emittedObservations(harness)) event['kind'],
];

/// Every observation event carried by the `observations_up` frames so far.
List<Map<String, Object?>> _emittedObservations(_Harness harness) => [
  for (final frame in harness.emitted)
    if (frame['type'] == 'observations_up') ..._eventsOf(frame),
];

/// The `rest` events the phone still owes a receipt for.
List<Map<String, Object?>> _pendingRests(WatchSessionEngine engine) => [
  for (final frame in engine.pendingObservations()) ..._eventsOf(frame),
]..retainWhere((event) => event['kind'] == WatchObservationKind.rest);

/// The events one `observations_up` envelope carries.
List<Map<String, Object?>> _eventsOf(Map<String, Object?> frame) => [
  for (final event in _asObject(frame['payload'])['events']! as List)
    _asObject(event),
];

/// Asserts one travelled rest names its window, the entry it followed, and the
/// effort that entry belongs to.
void _expectRest(
  Map<String, Object?> event, {
  required DateTime startedAt,
  required DateTime endedAt,
  required String afterEntryId,
}) {
  expect(event['startedAt'], utcIso(startedAt));
  expect(event['endedAt'], utcIso(endedAt));
  expect(event['afterEntryId'], afterEntryId);
  expect(
    event['entryId'],
    event['eventId'],
    reason: 'the frame carries one identifier as both, as every event does',
  );
  expect(event['loggedAt'], utcIso(endedAt));
}

Map<String, Object?> _asObject(Object? value) =>
    (value as Map).cast<String, Object?>();

Map<String, Object?> _readJson(String relativePath) => _asObject(
  jsonDecode(
    File('${Directory.current.path}/$relativePath').readAsStringSync(),
  ),
);

/// Every schema document, keyed the way `$ref` addresses it — relative to
/// `schemas/`. Duplicated from `sync_protocol_fixtures_test.dart` on purpose:
/// the engine's pipeline is validated against the same documents the gate uses,
/// loaded from the repository rather than from an asset bundle.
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

/// The session the phone's reference reconciler would have built for the same
/// engine session — used to prove the watch's output materialises on the phone.
SyncSessionReconciler _phoneSession(
  String sessionId,
  List<Map<String, Object?>> slots,
) => SyncSessionReconciler.fromSnapshot({
  'sessionId': sessionId,
  'status': 'active',
  'revision': 0,
  'currentExerciseIndex': 0,
  'exercises': slots,
  'entries': const <Object?>[],
  'timers': <String, Object?>{},
});

class _Harness {
  _Harness({WatchSessionStore? store, this.sessionId = 's-watch-1'})
    : clock = _Clock(DateTime.utc(2026, 7, 13, 6)),
      store = store ?? InMemoryWatchSessionStore();

  final _Clock clock;
  final WatchSessionStore store;
  final String sessionId;
  final List<Map<String, Object?>> emitted = [];
  int _ids = 0;

  /// A fresh engine over the same storage — a relaunch, not a hand-over.
  WatchSessionEngine newEngine() => WatchSessionEngine(
    store,
    onEmit: emitted.add,
    validator: _validator(),
    clock: clock.call,
    idFactory: () => 'rec-${++_ids}',
    sessionIdFactory: () => sessionId,
  );

  /// An engine that has already restored, i.e. one that is running.
  Future<WatchSessionEngine> runningEngine({WatchSessionEngine? engine}) async {
    final live = engine ?? newEngine();
    await live.restore();
    return live;
  }
}

void main() {
  group('S-001 force-kill restores an in-progress session', () {
    test('restores entries, position, and the wall-clock round timer', () async {
      final harness = _Harness();
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: 'resistance_lifting',
        exercises: [_exercise('sx-bench'), _exercise('sx-plank')],
      );

      for (final entryId in ['e-1', 'e-2', 'e-3']) {
        await engine.appendObservation(
          _setEvent(harness.clock, entryId: entryId),
        );
        harness.clock.advance(const Duration(minutes: 2));
      }
      await engine.startTimer(
        WatchTimerKind.round,
        plannedDurationMs: const Duration(minutes: 3).inMilliseconds,
      );

      // Killed 30 s into the round timer; relaunched two minutes later.
      harness.clock.advance(const Duration(seconds: 30));
      await engine.advanceExercise();
      harness.clock.advance(const Duration(minutes: 2));

      final relaunched = await harness.runningEngine();

      expect(relaunched.session!.currentExerciseIndex, 1);
      expect(relaunched.session!.status, WatchSessionStatus.active);
      expect(relaunched.observations.map((record) => record.entryId), [
        'e-1',
        'e-2',
        'e-3',
      ]);
      expect(relaunched.observations.first.payload['reps'], 5);

      final round = relaunched.timerFor(WatchTimerKind.round)!;
      expect(round.state, WatchTimerState.running);
      expect(
        remainingMs(round, harness.clock.now),
        const Duration(minutes: 3).inMilliseconds -
            const Duration(minutes: 2, seconds: 30).inMilliseconds,
        reason:
            'remaining time derives from startedAt and the current clock, '
            'never from a counter frozen at kill time',
      );
    });

    test(
      'a paused timer restores paused, with its remaining time held',
      () async {
        final harness = _Harness();
        final engine = await harness.runningEngine();
        await engine.createSession(
          modality: null,
          exercises: [_exercise('sx-plank')],
        );

        await engine.startTimer(
          WatchTimerKind.round,
          plannedDurationMs: const Duration(minutes: 2).inMilliseconds,
        );
        harness.clock.advance(const Duration(seconds: 20));
        await engine.pauseTimer();

        final relaunched = await harness.runningEngine();
        final round = relaunched.timerFor(WatchTimerKind.round)!;

        expect(round.state, WatchTimerState.paused);
        expect(
          remainingMs(round, harness.clock.now),
          const Duration(minutes: 2).inMilliseconds -
              const Duration(seconds: 20).inMilliseconds,
        );
      },
    );

    test('restoring over an untouched store yields no session', () async {
      final harness = _Harness();
      final engine = await harness.runningEngine();

      expect(engine.session, isNull);
      expect(engine.observations, isEmpty);
      expect(engine.timerFor(WatchTimerKind.rest), isNull);
    });
  });

  group('S-002 reboot restores the session identically', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('watch_session_');
      Hive.init(tempDir.path);
    });

    tearDown(() async {
      await Hive.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test('a session persisted through Hive survives a reboot', () async {
      final first = _Harness(store: HiveWatchSessionStore());
      final engine = await first.runningEngine();
      await engine.createSession(
        modality: 'cardio_endurance',
        exercises: [_exercise('sx-row')],
      );
      await engine.appendObservation(_setEvent(first.clock, entryId: 'e-1'));
      await engine.startTimer(
        WatchTimerKind.elapsed,
        plannedDurationMs: const Duration(minutes: 10).inMilliseconds,
      );
      first.clock.advance(const Duration(minutes: 4));

      // Reboot: every box is closed, then a brand-new store opens the same
      // files and a brand-new engine restores from them.
      await Hive.close();
      Hive.init(tempDir.path);

      final second = _Harness(
        store: HiveWatchSessionStore(),
        sessionId: first.sessionId,
      );
      second.clock.now = first.clock.now;
      final relaunched = await second.runningEngine();

      expect(relaunched.session!.modality, 'cardio_endurance');
      expect(
        relaunched.session!.startedAt,
        first.clock.now.subtract(const Duration(minutes: 4)),
      );
      expect(relaunched.observations.map((r) => r.entryId), ['e-1']);
      expect(
        remainingMs(
          relaunched.timerFor(WatchTimerKind.elapsed)!,
          second.clock.now,
        ),
        const Duration(minutes: 6).inMilliseconds,
      );
    });
  });

  group('S-331 a rest does not survive the workout', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('watch_rest_finish_');
      Hive.init(tempDir.path);
    });

    tearDown(() async {
      await Hive.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test('S-331 the rest is stopped at the end, and gone after a rebuild', () async {
      final first = _Harness(store: HiveWatchSessionStore());
      final engine = await first.runningEngine();
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );
      await engine.appendObservation(
        _setEvent(first.clock, entryId: 'entry-1'),
      );
      final t0 = first.clock.now;
      await engine.startTimer(WatchTimerKind.rest);

      first.clock.advance(const Duration(seconds: 30));
      await engine.finishSession();

      expect(
        engine.timerFor(WatchTimerKind.rest)!.state,
        WatchTimerState.stopped,
      );
      expect(
        engine.timerFor(WatchTimerKind.rest)!.stoppedAt,
        t0.add(const Duration(seconds: 30)),
      );
      expect(
        engine.observations.map((row) => row.kind),
        ['set', 'rest', WatchObservationKind.sessionEnd],
      );

      // Rebuild: every box is closed, then a brand-new store opens the same
      // files and a brand-new engine restores from them.
      await Hive.close();
      Hive.init(tempDir.path);

      final second = _Harness(
        store: HiveWatchSessionStore(),
        sessionId: first.sessionId,
      );
      second.clock.now = first.clock.now;
      final relaunched = await second.runningEngine();

      expect(relaunched.session!.status, WatchSessionStatus.completed);
      expect(
        relaunched.timerFor(WatchTimerKind.rest)!.state,
        WatchTimerState.stopped,
        reason: 'no rest survives the workout it was running in',
      );
      expect(
        relaunched.observations.map((row) => row.kind),
        ['set', 'rest', WatchObservationKind.sessionEnd],
        reason: 'and the rest the end emitted is stored, so the phone still '
            'owes it a receipt — along with the end the finish captured '
            '(S-16001)',
      );
      expect(
        relaunched.session!.exercises.map((slot) => slot['sessionExerciseId']),
        ['sx-bench'],
        reason: "the terminal row kept the slot the rest hung on",
      );
    });
  });

  // Phase 5.Z shape A: 33 of 200 random seeds ended a session and then started
  // a rest on it (see the plan's `.evidence.md`, "Phase 5.Z"). D-14603 says an
  // end stops every timer of that session; a start after the end is not a start.
  group('D-14603 a timer after the end starts nothing', () {
    test('D-14603 a rest tapped on a finished session is no rest at all', () async {
      final harness = _Harness();
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );
      harness.clock.advance(const Duration(seconds: 30));
      await engine.finishSession();
      final emittedAtEnd = harness.emitted.length;

      harness.clock.advance(const Duration(seconds: 5));
      final started = await engine.startTimer(WatchTimerKind.rest);

      expect(engine.session!.status, WatchSessionStatus.completed);
      expect(
        started.state,
        WatchTimerState.stopped,
        reason: 'the returned timer is the one that applies: none',
      );
      expect(
        engine.timerFor(WatchTimerKind.rest),
        isNull,
        reason: 'nothing runs on an ended session',
      );
      expect(
        harness.emitted.skip(emittedAtEnd).map((frame) => frame['type']),
        isNot(contains('timer_state')),
        reason: 'and nothing claims a rest started, so the phone mirrors none',
      );
    });

    test('D-14603 a rest tapped on an abandoned session is no rest either', () async {
      final harness = _Harness();
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );
      await engine.abandonSession();
      final emittedAtEnd = harness.emitted.length;

      await engine.startTimer(WatchTimerKind.rest);

      expect(engine.timerFor(WatchTimerKind.rest), isNull);
      expect(
        harness.emitted.skip(emittedAtEnd).map((frame) => frame['type']),
        isNot(contains('timer_state')),
      );
    });

    test('D-14603 a phone timer frame starts nothing on an ended session', () async {
      final harness = _Harness();
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );
      final sessionId = engine.session!.sessionId;
      await engine.finishSession();

      await engine.applyMessage(
        _timerStateOf(
          sessionId,
          messageId: 'msg-late-rest',
          timers: {'rest': _runningRest('2026-07-13T06:29:50Z')},
        ),
      );

      expect(
        engine.timerFor(WatchTimerKind.rest),
        isNull,
        reason: 'a frame that arrives after the end cannot start a timer either',
      );
    });
  });

  group('S-003 logging with the phone unreachable delivers exactly once', () {
    test(
      'every entry is persisted, emitted, and re-emitted with its identity',
      () async {
        final harness = _Harness();
        final engine = await harness.runningEngine();
        await engine.createSession(
          modality: null,
          exercises: [_exercise('sx-bench')],
        );

        for (final entryId in ['e-1', 'e-2', 'e-3']) {
          await engine.appendObservation(
            _setEvent(harness.clock, entryId: entryId),
          );
          harness.clock.advance(const Duration(minutes: 1));
        }

        // A session start announces itself — its lifecycle frame, then the
        // snapshot the wrist now sends (D-91) — and the three entries follow.
        expect(harness.emitted.map((envelope) => envelope['type']), [
          'session_lifecycle',
          'session_snapshot',
          'observations_up',
          'observations_up',
          'observations_up',
        ]);

        // Killed before anything left the watch: the replay rebuilds the same
        // events from persisted rows rather than inventing new ones.
        final logged = harness.emitted
            .where((envelope) => envelope['type'] == 'observations_up')
            .toList();
        final relaunched = await harness.runningEngine();
        final replay = relaunched.pendingObservations();
        expect(replay.map((envelope) => envelope['messageId']), [
          for (final envelope in logged) envelope['messageId'],
        ]);

        final phone = _phoneSession(harness.sessionId, [_exercise('sx-bench')]);
        for (final envelope in [...harness.emitted, ...replay]) {
          expect(_validator().validateEnvelope(envelope), isEmpty);
          phone.applyMessage(envelope);
        }

        final entries = phone.convergedState()['entries']! as List;
        expect(entries, hasLength(3));
        expect(
          entries.map((entry) => _asObject(entry)['entryId']),
          ['e-1', 'e-2', 'e-3'],
          reason: 're-delivery must not duplicate: the phone keys on eventId',
        );
      },
    );
  });

  group('S-004 append-only enforcement at the storage API', () {
    test('the store contract is append-only, and the engine keeps to it', () async {
      // Exactly nine names are deliberate. `pruneConfirmed`,
      // `pruneSensorSamples`, `pruneBests`, `pruneWater`, `pruneWaterTaps`
      // (plan 302, drops confirmed water taps older than a cutoff) and
      // `pruneExerciseBatches` (plan 312, drops the batches of every version
      // but the one the wrist activated) are the ways anything leaves the
      // store, and each is gated on having nothing left to lose: confirmed
      // observations for the first, for the second a session that is over whose
      // numbers the phone has already recorded in full, and for `pruneBests`
      // and `pruneWater` every frame but the newest one the wrist applied
      // (plans 288 and 290). `pruneSettledSessions` (plan 338, retires settled
      // workouts beyond the newest 20 whose entries the phone has in full) is
      // the launch retire of whole workouts. A further prune, or a wider gate,
      // has to be added here on purpose.
      const allowed = {
        'append',
        'readAll',
        'pruneConfirmed',
        'pruneSensorSamples',
        'pruneBests',
        'pruneWater',
        'pruneExerciseBatches',
        'pruneWaterTaps',
        'pruneSettledSessions',
      };

      final sessionLayer =
          Directory('${Directory.current.path}/lib/watch/session')
              .listSync()
              .whereType<File>()
              .where((file) => file.path.endsWith('.dart'))
              .toList();
      expect(sessionLayer, isNotEmpty);

      for (final file in sessionLayer) {
        final declared = _declaredMethods(
          _stripComments(file.readAsStringSync()),
        );
        expect(
          declared.where(_mutatingName.hasMatch),
          isEmpty,
          reason:
              '${file.path} declares a mutating operation. Synced entities are '
              'append-only: nothing may be named for a mutation.',
        );
      }

      // Every store is pinned to the same public surface, not just the
      // interface: a method added to an implementation is a mutation entry
      // point the rule forbids, wherever it lives.
      final stores = sessionLayer
          .where((file) => file.path.endsWith('store.dart'))
          .toList();
      expect(stores, isNotEmpty);

      for (final store in stores) {
        final exposed = _declaredMethods(
          _stripComments(store.readAsStringSync()),
        ).where((name) => !name.startsWith('_'));
        expect(
          exposed,
          unorderedEquals(allowed),
          reason:
              '${store.uri.pathSegments.last} exposes $exposed. The store '
              'contract is exactly ${allowed.join(', ')}; anything else is a '
              'mutation entry point the append-only rule forbids.',
        );
      }

      final engineSource = _stripComments(
        File(
          '${Directory.current.path}/lib/watch/session/watch_session_engine.dart',
        ).readAsStringSync(),
      );
      expect(
        RegExp(r'(?<![\w])_store\.(\w+)')
            .allMatches(engineSource)
            .map((match) => match.group(1)!)
            .toSet()
            .difference(allowed),
        isEmpty,
        reason:
            'the engine reaches for a store method outside the append-only '
            'contract',
      );
    });

    test(
      'every record type is written through one append entry point',
      () async {
        final store = InMemoryWatchSessionStore();
        final clock = _Clock(DateTime.utc(2026, 7, 13, 6));

        await store.append(
          WatchSessionRecord(
            recordId: 's-1',
            sessionId: 's-1',
            recordedAt: clock.now,
            startedAt: clock.now,
            modality: null,
            source: 'watch',
            status: WatchSessionStatus.active,
            currentExerciseIndex: 0,
            exercises: [_exercise('sx-bench')],
          ),
        );

        expect(
          (await store.readAll()).sessions.map((record) => record.sessionId),
          ['s-1'],
        );
        expect(store, isA<WatchSessionStore>());
      },
    );
  });

  group('S-005 unconfirmed data is never pruned', () {
    test(
      'retention keeps unconfirmed entries and drops only confirmed ones',
      () async {
        final harness = _Harness();
        final engine = await harness.runningEngine();
        await engine.createSession(
          modality: null,
          exercises: [_exercise('sx-bench')],
        );

        for (final entryId in ['e-1', 'e-2', 'e-3', 'e-4', 'e-5']) {
          await engine.appendObservation(
            _setEvent(harness.clock, entryId: entryId),
          );
        }
        await engine.confirmObservations(['e-1', 'e-2']);

        final pruned = await engine.pruneConfirmed();

        expect(pruned.toSet(), {'e-1', 'e-2'});
        expect(engine.observations.map((record) => record.entryId), [
          'e-3',
          'e-4',
          'e-5',
        ]);
        expect(
          (await harness.store.readAll()).observations.map((r) => r.entryId),
          ['e-3', 'e-4', 'e-5'],
        );
        expect(
          engine.pendingObservations().map((envelope) => envelope['messageId']),
          hasLength(3),
          reason: 'what the phone has not confirmed is still owed to it',
        );
      },
    );
  });

  group('S-006 confirmed data may be pruned', () {
    test('a confirmed entry is pruned once retention runs', () async {
      final harness = _Harness();
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );
      await engine.appendObservation(_setEvent(harness.clock, entryId: 'e-1'));

      await engine.confirmObservations(['e-1']);
      expect(
        engine.observations.single.confirmedAt,
        harness.clock.now,
        reason:
            'confirmation is durable: the watch must remember what it may '
            'drop across a relaunch',
      );

      final relaunched = await harness.runningEngine();
      expect(await relaunched.pruneConfirmed(), ['e-1']);
      expect(relaunched.observations, isEmpty);
    });
  });

  group('S-48 a pruned row takes its lens with it (G3)', () {
    test('a pruned entry takes the phone\'s correction with it', () async {
      final harness = _Harness();
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );
      for (final entryId in ['e-1', 'e-2', 'e-3']) {
        await engine.appendObservation(
          _setEvent(harness.clock, entryId: entryId),
        );
      }
      expect(
        await engine.applyMessage(
          _structureChange(
            harness.sessionId,
            changeId: 'chg-correct-1',
            changes: [
              {
                'kind': 'correct_entry',
                'entryId': 'e-1',
                'correction': {'loadKg': 70},
              },
            ],
          ),
        ),
        isTrue,
      );
      expect(
        _shown(engine, 'e-1', 'loadKg'),
        70,
        reason: 'S-48 the phone\'s correction is what the wrist shows',
      );
      await engine.confirmObservations(['e-1', 'e-2']);

      expect(
        (await engine.pruneConfirmed()).toSet(),
        {'e-1', 'e-2'},
        reason: 'S-48 the confirmed rows are the ones dropped',
      );

      expect(
        await engine.applyMessage(
          _snapshot(
            harness.sessionId,
            messageId: 'msg-resend-1',
            revision: 7,
            entries: [_entry('e-1', loadKg: 60)],
          ),
        ),
        isTrue,
      );

      expect(engine.entries.map((entry) => entry.entryId), [
        'e-1',
        'e-3',
      ], reason: 'S-48 the re-carried id is a fresh row, and the unconfirmed entry is untouched');
      expect(
        _shown(engine, 'e-1', 'loadKg'),
        60,
        reason:
            'S-48/G3 a pruned row takes its correction with it: the fresh row '
            'shows what was delivered, not 70',
      );
    });

    test('a pruned entry takes the phone\'s deletion marker with it', () async {
      final harness = _Harness();
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );
      await engine.appendObservation(_setEvent(harness.clock, entryId: 'e-1'));

      await engine.applyMessage(
        _structureChange(
          harness.sessionId,
          changeId: 'chg-delete-1',
          changes: [
            {'kind': 'delete_entry', 'entryId': 'e-1'},
          ],
        ),
      );
      expect(
        engine.entries,
        isEmpty,
        reason: 'S-48 the phone\'s deletion hides the entry',
      );

      await engine.confirmObservations(['e-1']);
      expect(await engine.pruneConfirmed(), [
        'e-1',
      ], reason: 'S-48 the deleted row is still a stored row, so a prune drops it');

      await engine.applyMessage(
        _snapshot(
          harness.sessionId,
          messageId: 'msg-resend-2',
          revision: 8,
          entries: [_entry('e-1', loadKg: 60)],
        ),
      );

      expect(
        engine.entries.map((entry) => entry.entryId),
        ['e-1'],
        reason:
            'S-48/G3 the deletion marker went with the pruned row, so a '
            're-carried id is shown again',
      );
    });
  });

  group('S-007 protocol fixture conformance', () {
    final manifest = _readJson('$_protocolRoot/fixtures/manifest.json');

    test(
      'every valid observations-up event flows through the emission pipeline',
      () async {
        final entries = (manifest['valid']! as List)
            .map(_asObject)
            .where((entry) => entry['type'] == 'observations_up');
        expect(entries, isNotEmpty);

        final validator = _validator();
        for (final entry in entries) {
          final fixture = _readJson('$_protocolRoot/fixtures/${entry['path']}');
          final events = (_asObject(fixture['payload'])['events']! as List).map(
            _asObject,
          );

          final harness = _Harness();
          final engine = await harness.runningEngine();
          await engine.createSession(modality: null);

          for (final event in events) {
            await engine.appendObservation(event);
          }

          final emitted = harness.emitted
              .where((envelope) => envelope['type'] == 'observations_up')
              .toList();
          expect(emitted, hasLength(events.length));
          for (final envelope in emitted) {
            expect(
              validator.validateEnvelope(envelope),
              isEmpty,
              reason: '${entry['path']} produced a non-conformant envelope',
            );
          }
        }
      },
    );

    test(
      'every invalid observations-up fixture is rejected before persisting',
      () async {
        final invalid = (manifest['invalid']! as List)
            .map(_asObject)
            .where((entry) => entry['type'] == 'observations_up');
        expect(invalid, isNotEmpty);

        for (final entry in invalid) {
          final fixture = _readJson('$_protocolRoot/fixtures/${entry['path']}');
          final events = (_asObject(fixture['payload'])['events']! as List)
              .map(_asObject)
              .toList(growable: false);

          final harness = _Harness();
          final engine = await harness.runningEngine();
          await engine.createSession(modality: null);

          for (final event in events) {
            expect(
              () => engine.appendObservation(event),
              throwsA(
                isA<WatchEmissionRejected>()
                    .having(
                      (error) => error.decision.rejectionCodes,
                      'rejectionCodes',
                      contains(entry['expectedCode']),
                    )
                    .having(
                      (error) => error.decision.rejections
                          .map((rejection) => rejection.message)
                          .join(' | '),
                      'message',
                      contains(entry['expectedReasonContains'] as String),
                    ),
              ),
              reason: '${entry['path']} must not reach storage',
            );
          }

          expect((await harness.store.readAll()).observations, isEmpty);
          expect(
            harness.emitted.where(
              (envelope) => envelope['type'] == 'observations_up',
            ),
            isEmpty,
            reason: 'a refused event is never emitted',
          );
        }
      },
    );

    test(
      'emitted timer messages carry timestamps and pause bookkeeping only',
      () async {
        final harness = _Harness();
        final engine = await harness.runningEngine();
        await engine.createSession(
          modality: null,
          exercises: [_exercise('sx-row')],
        );

        for (final kind in WatchTimerKind.all) {
          await engine.startTimer(kind);
          await engine.pauseTimer();
          await engine.resumeTimer();
        }

        final timerMessages = harness.emitted
            .where((envelope) => envelope['type'] == 'timer_state')
            .toList();
        expect(timerMessages, hasLength(WatchTimerKind.all.length * 3));

        final validator = _validator();
        for (final envelope in timerMessages) {
          expect(validator.validateEnvelope(envelope), isEmpty);
          final timers = _asObject(_asObject(envelope['payload'])['timers']!);
          for (final timer in timers.values) {
            expect(
              _asObject(timer).keys,
              isNot(contains(anyOf('remainingMs', 'remainingSeconds'))),
              reason:
                  'timers travel as timestamps; a receiver derives remaining '
                  'time from its own clock',
            );
          }
        }
      },
    );
  });

  group('S-77 the wrist refuses a foreign snapshot, silently', () {
    test(
      'S-77 a snapshot for another session changes nothing and says nothing',
      () async {
        final harness = _Harness(sessionId: 's-2');
        final engine = await harness.runningEngine();
        await engine.createSession(
          modality: 'resistance_lifting',
          exercises: [_exercise('sx-9')],
        );
        await engine.startTimer(WatchTimerKind.rest);
        harness.emitted.clear();

        final applied = await engine.applyMessage(
          _snapshotOf(
            's-1',
            messageId: 'msg-p-1',
            exercises: [_exercise('sx-1'), _exercise('sx-2')],
            entries: [_entry('e-p1')],
          ),
        );

        expect(applied, isFalse, reason: 'the phone is in its own session');
        expect(engine.session!.sessionId, 's-2');
        expect(engine.session!.status, WatchSessionStatus.active);
        expect(
          engine.session!.exercises.map((slot) => slot['sessionExerciseId']),
          ['sx-9'],
          reason: "the wrist is mid-workout; the phone's ladder is not its",
        );
        expect(
          engine.entries.map((entry) => entry.entryId),
          isNot(contains('e-p1')),
          reason: 'a foreign snapshot brings no entries with it',
        );
        expect(
          (await harness.store.readAll()).sessions,
          hasLength(1),
          reason: 'a refused snapshot writes no row of its own',
        );
        expect(
          engine.timerFor(WatchTimerKind.rest)!.state,
          WatchTimerState.running,
          reason: 'a refused frame is no reason for the wrist to stop anything',
        );
        expect(
          harness.emitted,
          isEmpty,
          reason: 'no receipt, no answer, no lifecycle — nothing at all',
        );
      },
    );

    test(
      'S-77 counter-case the same snapshot applies once the wrist has finished',
      () async {
        final harness = _Harness(sessionId: 's-2');
        final engine = await harness.runningEngine();
        await engine.createSession(
          modality: 'resistance_lifting',
          exercises: [_exercise('sx-9')],
        );
        await engine.finishSession();
        harness.emitted.clear();

        final snapshot = _snapshotOf(
          's-1',
          messageId: 'msg-p-1',
          exercises: [_exercise('sx-1'), _exercise('sx-2')],
        );

        expect(
          await engine.applyMessage(snapshot),
          isTrue,
          reason: "the phone's next workout is the ordinary case",
        );
        expect(engine.session!.sessionId, 's-1');
        expect(engine.session!.status, WatchSessionStatus.active);
        expect(
          engine.session!.exercises.map((slot) => slot['sessionExerciseId']),
          ['sx-1', 'sx-2'],
        );
      },
    );

    test(
      'S-77 counter-case a wrist with an empty ladder reserves nothing',
      () async {
        final harness = _Harness(sessionId: 's-2');
        final engine = await harness.runningEngine();
        await engine.createSession(modality: null);

        expect(
          await engine.applyMessage(
            _snapshotOf('s-1', messageId: 'msg-p-1'),
          ),
          isTrue,
          reason: 'no exercise to interrupt means nothing to refuse',
        );
        expect(engine.session!.sessionId, 's-1');
      },
    );
  });

  group('S-78 a frame naming a session the wrist does not hold changes nothing', () {
    late _Harness harness;
    late WatchSessionEngine engine;

    setUp(() async {
      harness = _Harness(sessionId: 's-2');
      engine = await harness.runningEngine();
      await engine.createSession(
        modality: 'resistance_lifting',
        exercises: [_exercise('sx-9')],
      );
      await engine.startTimer(WatchTimerKind.rest);
      harness.emitted.clear();
    });

    /// The frame is refused by the session guard: nothing applied, nothing
    /// stored, nothing emitted — and `s-2` is untouched.
    Future<void> refused(Map<String, Object?> frame) async {
      final before = await harness.store.readAll();
      expect(await engine.applyMessage(frame), isFalse, reason: 'D-79');
      expect(engine.session!.sessionId, 's-2');
      expect(engine.session!.status, WatchSessionStatus.active);
      expect(
        engine.session!.exercises.map((slot) => slot['sessionExerciseId']),
        ['sx-9'],
        reason: 'a frame naming another session is about another session',
      );
      expect(engine.session!.currentExerciseIndex, 0);
      final after = await harness.store.readAll();
      expect(after.sessions, hasLength(before.sessions.length));
      expect(after.timers, hasLength(before.timers.length));
      expect(harness.emitted, isEmpty);
    }

    test('S-78 a lifecycle for another session concerns nobody here', () async {
      await refused(
        _lifecycleOf(
          's-1',
          messageId: 'msg-life-1',
          state: WatchLifecycleState.completed,
        ),
      );
    });

    test('S-78 an advanced position for another session moves nothing', () async {
      await refused(
        _lifecycleOf(
          's-1',
          messageId: 'msg-life-2',
          state: WatchLifecycleState.exerciseAdvanced,
          exerciseIndex: 0,
        ),
      );
    });

    test('S-78 timer state for another session adopts no timer', () async {
      await refused(
        _timerStateOf(
          's-1',
          messageId: 'msg-timers-1',
          timers: {'rest': _runningRest('2026-07-13T06:29:50Z')},
        ),
        // The wrist's own rest reads the wrist's own row, not the phone's.
      );
      expect(
        engine.timerFor(WatchTimerKind.rest)!.recordId,
        startsWith('rec-'),
        reason: 'the wrist keeps its own row',
      );
    });

    test('S-78 a structure change for another session writes no row', () async {
      await refused(
        _structureChange(
          's-1',
          changeId: 'chg-foreign-1',
          changes: [
            {'kind': 'remove_exercise', 'sessionExerciseId': 'sx-9'},
          ],
        ),
      );
    });

    test('S-78 an exercise push for another session lands nowhere', () async {
      await refused(
        _exercisePush('s-1', messageId: 'msg-push-1', slot: 'sx-10'),
      );
    });
  });

  group('S-81 a re-delivered frame changes nothing', () {
    test('S-81 the same snapshot twice leaves one row, one ladder', () async {
      final harness = _Harness();
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: 'resistance_lifting',
        exercises: [_exercise('sx-bench')],
      );
      final snapshot = _snapshotOf(
        's-watch-1',
        messageId: 'msg-replayed-1',
        entries: [_entry('e-p1')],
        timers: {'rest': _runningRest('2026-07-13T06:20:00Z')},
      );

      await engine.applyMessage(snapshot);
      final once = await harness.store.readAll();

      await engine.applyMessage(snapshot);
      final twice = await harness.store.readAll();

      expect(twice.sessions, hasLength(once.sessions.length));
      expect(twice.timers, hasLength(once.timers.length));
      expect(
        twice.sessions.map((row) => row.recordId).toList(),
        once.sessions.map((row) => row.recordId).toList(),
        reason: 'the same message mints no second row id',
      );
      expect(
        engine.session!.exercises.map((slot) => slot['sessionExerciseId']),
        ['sx-bench'],
      );
      expect(engine.session!.status, WatchSessionStatus.active);
    });
  });

  group('S-145 a phone entry of any kind is the wrist\'s own', () {
    test(
      'S-145 the twin applies the phone\'s timed, hold and round entries once '
      'each, with the phone\'s fields, and a re-statement doubles nothing',
      () async {
        // The phone's ladder, as its projection writes it: one slot per kind,
        // the declared effort kind the phone stores for the slot.
        List<Map<String, Object?>> ladder() => [
          {
            'sessionExerciseId': 'sx-plank',
            'exerciseId': 'ex-plank',
            'name': 'Plank',
            'effortKind': 'timed',
            'capabilities': ['time'],
          },
          {
            'sessionExerciseId': 'sx-hold',
            'exerciseId': 'ex-plank',
            'name': 'Plank',
            'effortKind': 'drill',
            'capabilities': ['hold'],
          },
          {
            'sessionExerciseId': 'sx-burpee',
            'exerciseId': 'ex-burpee',
            'name': 'Burpees',
            'effortKind': 'round',
            'capabilities': ['rounds'],
          },
        ];

        final harness = _Harness();
        final engine = await harness.runningEngine();
        await engine.createSession(modality: null, exercises: ladder());

        // One snapshot from the phone, carrying the three kinds the wrist used
        // to be sent nothing about (D-130), in the order the phone sorts them
        // by (`PhoneEntries.ordered`).
        final snapshot = _snapshotOf(
          's-watch-1',
          messageId: 'msg-145-1',
          exercises: ladder(),
          entries: [
            {
              'entryId': 'entry-sx-plank-0',
              'eventId': 'entry-sx-plank-0',
              'kind': 'timed',
              'loggedAt': '2026-07-13T06:01:00Z',
              'sessionExerciseId': 'sx-plank',
              'exerciseId': 'ex-plank',
              'startedAt': '2026-07-13T06:00:00Z',
              'endedAt': '2026-07-13T06:01:00Z',
            },
            {
              'entryId': 'entry-sx-hold-0',
              'eventId': 'entry-sx-hold-0',
              'kind': 'hold',
              'loggedAt': '2026-07-13T06:03:00Z',
              'sessionExerciseId': 'sx-hold',
              'exerciseId': 'ex-plank',
              'startedAt': '2026-07-13T06:02:00Z',
              'endedAt': '2026-07-13T06:03:00Z',
              'extraLoadKg': 12.0,
            },
            {
              'entryId': 'entry-sx-burpee-0',
              'eventId': 'entry-sx-burpee-0',
              'kind': 'round',
              'loggedAt': '2026-07-13T06:05:00Z',
              'sessionExerciseId': 'sx-burpee',
              'exerciseId': 'ex-burpee',
              'startedAt': '2026-07-13T06:04:00Z',
              'endedAt': '2026-07-13T06:05:00Z',
              'roundNumber': 1,
              'pausedMs': 5000,
            },
          ],
        );
        expect(
          _validator().validateEnvelope(snapshot),
          isEmpty,
          reason: 'S-145 the fixture is the shape the phone really sends',
        );

        expect(await engine.applyMessage(snapshot), isTrue);
        expect(
          [for (final entry in engine.entries) entry.entryId],
          ['entry-sx-plank-0', 'entry-sx-hold-0', 'entry-sx-burpee-0'],
          reason:
              'S-145 the twin holds each kind once, in the phone\'s own order',
        );
        expect(
          [
            _shown(engine, 'entry-sx-plank-0', 'kind'),
            _shown(engine, 'entry-sx-plank-0', 'sessionExerciseId'),
            _shown(engine, 'entry-sx-plank-0', 'startedAt'),
            _shown(engine, 'entry-sx-plank-0', 'endedAt'),
          ],
          ['timed', 'sx-plank', '2026-07-13T06:00:00Z', '2026-07-13T06:01:00Z'],
          reason: 'S-145 the timed entry keeps the window the phone timed',
        );
        expect(
          [
            _shown(engine, 'entry-sx-hold-0', 'kind'),
            _shown(engine, 'entry-sx-hold-0', 'extraLoadKg'),
            _shown(engine, 'entry-sx-hold-0', 'endedAt'),
          ],
          ['hold', 12.0, '2026-07-13T06:03:00Z'],
          reason: 'S-145 the hold keeps the weight it was held with',
        );
        expect(
          [
            _shown(engine, 'entry-sx-burpee-0', 'kind'),
            _shown(engine, 'entry-sx-burpee-0', 'roundNumber'),
            _shown(engine, 'entry-sx-burpee-0', 'pausedMs'),
          ],
          ['round', 1, 5000],
          reason: 'S-145 the round keeps its number and the time it spent paused',
        );
        expect(
          engine.observations
              .where((row) => row.sessionId == 's-watch-1')
              .map((row) => row.recordId)
              .toSet(),
          {'entry-sx-plank-0', 'entry-sx-hold-0', 'entry-sx-burpee-0'},
          reason: 'S-145 each entry is stored under its own id, once',
        );

        // The phone re-states the same answer — a re-delivered frame.
        expect(await engine.applyMessage(snapshot), isTrue);
        expect(
          [for (final entry in engine.entries) entry.entryId],
          ['entry-sx-plank-0', 'entry-sx-hold-0', 'entry-sx-burpee-0'],
          reason: 'S-145 a re-statement doubles none of the three kinds',
        );
        expect(
          engine.observations.where((row) => row.sessionId == 's-watch-1'),
          hasLength(3),
          reason: 'S-145 the store keeps one row per entry, however often it is sent',
        );
        expect(
          engine.pendingObservations(),
          isEmpty,
          reason: 'S-145 nothing is owed: the phone already has what it sent',
        );
      },
    );

    test(
      'S-145 the twin shows the phone\'s entries by loggedAt, whatever order '
      'the frame carried them in',
      () async {
        final exercises = [
          {
            'sessionExerciseId': 'sx-plank',
            'exerciseId': 'ex-plank',
            'name': 'Plank',
            'effortKind': 'timed',
            'capabilities': ['time'],
          },
          {
            'sessionExerciseId': 'sx-hold',
            'exerciseId': 'ex-plank',
            'name': 'Plank',
            'effortKind': 'drill',
            'capabilities': ['hold'],
          },
          {
            'sessionExerciseId': 'sx-burpee',
            'exerciseId': 'ex-burpee',
            'name': 'Burpees',
            'effortKind': 'round',
            'capabilities': ['rounds'],
          },
        ];

        final harness = _Harness();
        final engine = await harness.runningEngine();
        await engine.createSession(modality: null, exercises: exercises);

        // The three kinds in the frame's reverse order: what the wrist shows is
        // ordered by when the work happened, not by how the frame happened to
        // be assembled.
        final snapshot = _snapshotOf(
          's-watch-1',
          messageId: 'msg-145-2',
          exercises: exercises,
          entries: [
            {
              'entryId': 'entry-sx-burpee-0',
              'eventId': 'entry-sx-burpee-0',
              'kind': 'round',
              'loggedAt': '2026-07-13T06:05:00Z',
              'sessionExerciseId': 'sx-burpee',
              'exerciseId': 'ex-burpee',
              'startedAt': '2026-07-13T06:04:00Z',
              'endedAt': '2026-07-13T06:05:00Z',
              'roundNumber': 1,
            },
            {
              'entryId': 'entry-sx-hold-0',
              'eventId': 'entry-sx-hold-0',
              'kind': 'hold',
              'loggedAt': '2026-07-13T06:03:00Z',
              'sessionExerciseId': 'sx-hold',
              'exerciseId': 'ex-plank',
              'startedAt': '2026-07-13T06:02:00Z',
              'endedAt': '2026-07-13T06:03:00Z',
              'extraLoadKg': 12.0,
            },
            {
              'entryId': 'entry-sx-plank-0',
              'eventId': 'entry-sx-plank-0',
              'kind': 'timed',
              'loggedAt': '2026-07-13T06:01:00Z',
              'sessionExerciseId': 'sx-plank',
              'exerciseId': 'ex-plank',
              'startedAt': '2026-07-13T06:00:00Z',
              'endedAt': '2026-07-13T06:01:00Z',
            },
          ],
        );

        expect(await engine.applyMessage(snapshot), isTrue);
        expect(
          [for (final entry in engine.entries) entry.entryId],
          ['entry-sx-plank-0', 'entry-sx-hold-0', 'entry-sx-burpee-0'],
          reason:
              'S-145 the three kinds are shown in the order they were logged',
        );
      },
    );
  });

  group('Timer derivation', () {
    test('remaining time follows the clock across every state', () {
      final start = DateTime.utc(2026, 7, 13, 6);
      WatchTimerRecord timer({
        DateTime? pausedAt,
        DateTime? stoppedAt,
        int accumulatedPauseMs = 0,
        int? plannedDurationMs,
      }) => WatchTimerRecord(
        recordId: 't-1',
        sessionId: 's-1',
        recordedAt: start,
        kind: WatchTimerKind.rest,
        startedAt: start,
        pausedAt: pausedAt,
        stoppedAt: stoppedAt,
        accumulatedPauseMs: accumulatedPauseMs,
        plannedDurationMs: plannedDurationMs,
      );

      final running = timer(plannedDurationMs: 180000);
      expect(
        activeElapsedMs(running, start.add(const Duration(seconds: 45))),
        45000,
      );
      expect(
        remainingMs(running, start.add(const Duration(seconds: 45))),
        135000,
      );
      expect(
        remainingMs(running, start.add(const Duration(minutes: 30))),
        0,
        reason: 'a finished timer reads zero, never a negative remainder',
      );

      final paused = timer(
        pausedAt: start.add(const Duration(seconds: 30)),
        plannedDurationMs: 180000,
      );
      expect(
        remainingMs(paused, start.add(const Duration(hours: 1))),
        150000,
        reason: 'pause freezes the remaining time',
      );

      final resumed = timer(
        accumulatedPauseMs: 45000,
        plannedDurationMs: 180000,
      );
      expect(
        activeElapsedMs(resumed, start.add(const Duration(minutes: 2))),
        75000,
        reason: 'paused time is accounted for, not counted as work',
      );

      final stopped = timer(
        stoppedAt: start.add(const Duration(seconds: 10)),
        plannedDurationMs: 180000,
      );
      expect(
        remainingMs(stopped, start.add(const Duration(hours: 2))),
        170000,
        reason: 'a stopped timer stops moving',
      );

      expect(
        remainingMs(timer(), start.add(const Duration(minutes: 5))),
        isNull,
        reason: 'an elapsed timer has no remaining time',
      );
    });

    test(
      'pause and resume accumulate the pause without touching startedAt',
      () async {
        final harness = _Harness();
        final engine = await harness.runningEngine();
        await engine.createSession(
          modality: null,
          exercises: [_exercise('sx-row')],
        );

        await engine.startTimer(
          WatchTimerKind.round,
          plannedDurationMs: const Duration(minutes: 2).inMilliseconds,
        );
        harness.clock.advance(const Duration(seconds: 30));
        await engine.pauseTimer();
        harness.clock.advance(const Duration(seconds: 40));
        await engine.resumeTimer();
        harness.clock.advance(const Duration(seconds: 20));

        final round = engine.timerFor(WatchTimerKind.round)!;
        expect(
          round.startedAt,
          harness.clock.now.subtract(const Duration(minutes: 1, seconds: 30)),
        );
        expect(round.accumulatedPauseMs, 40000);
        expect(round.state, WatchTimerState.running);
        expect(
          remainingMs(round, harness.clock.now),
          const Duration(minutes: 2).inMilliseconds -
              const Duration(seconds: 50).inMilliseconds,
        );
      },
    );

    test('a stored rest row never carries its stale plan onto the wire', () {
      final start = DateTime.utc(2026, 7, 13, 6);
      WatchTimerRecord row(String kind, {int? plannedDurationMs}) =>
          WatchTimerRecord(
            recordId: 't-$kind',
            sessionId: 's-1',
            recordedAt: start,
            kind: kind,
            startedAt: start,
            plannedDurationMs: plannedDurationMs,
          );

      // A row written before the rest became a count-up still stores a plan…
      final rest = row(WatchTimerKind.rest, plannedDurationMs: 90000);
      expect(rest.toJson()['plannedDurationMs'], 90000);
      expect(
        rest.toTimerJson().containsKey('plannedDurationMs'),
        isFalse,
        reason: 'a rest is a count-up: its frame carries no planned length',
      );

      // …and every other kind still sends the length it was started with.
      final round = row(WatchTimerKind.round, plannedDurationMs: 60000);
      expect(round.toTimerJson()['plannedDurationMs'], 60000);
    });

    test('advancing past the last exercise stays on it', () async {
      final harness = _Harness();
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench'), _exercise('sx-row')],
      );

      await engine.advanceExercise();
      await engine.advanceExercise();
      expect(engine.session!.currentExerciseIndex, 1);

      await engine.finishSession();
      expect(engine.session!.status, WatchSessionStatus.completed);
    });
  });

  group('Closing a session', () {
    test(
      'abandoning keeps what was already logged, across a relaunch',
      () async {
        final harness = _Harness();
        final engine = await harness.runningEngine();
        await engine.createSession(
          modality: null,
          exercises: [_exercise('sx-bench')],
        );
        for (final entryId in ['e-1', 'e-2']) {
          await engine.appendObservation(
            _setEvent(harness.clock, entryId: entryId),
          );
        }

        await engine.abandonSession();
        expect(engine.session!.status, WatchSessionStatus.abandoned);

        final relaunched = await harness.runningEngine();
        expect(relaunched.session!.status, WatchSessionStatus.abandoned);
        expect(
          relaunched.observations.map((record) => record.entryId),
          ['e-1', 'e-2', WatchSessionCapture.sessionEndId(harness.sessionId)],
          reason: 'giving up on the session does not discard work already '
              'logged, and the end the discard captured is stored with it '
              '(S-16002)',
        );
      },
    );
  });

  group('Stopping a timer', () {
    test('a stopped timer freezes the time it had reached', () async {
      final harness = _Harness();
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-row')],
      );

      await engine.startTimer(
        WatchTimerKind.round,
        plannedDurationMs: const Duration(minutes: 3).inMilliseconds,
      );
      harness.clock.advance(const Duration(seconds: 45));
      await engine.stopTimer();

      final stopped = engine.timerFor(WatchTimerKind.round)!;
      expect(stopped.state, WatchTimerState.stopped);
      expect(stopped.stoppedAt, harness.clock.now);

      // Killed ten minutes after the stop: the readout derives from the stored
      // stop instant, so it must not have kept counting.
      harness.clock.advance(const Duration(minutes: 10));
      final relaunched = await harness.runningEngine();
      final restored = relaunched.timerFor(WatchTimerKind.round)!;
      expect(restored.state, WatchTimerState.stopped);
      expect(
        remainingMs(restored, harness.clock.now),
        const Duration(minutes: 2, seconds: 15).inMilliseconds,
      );
    });
  });

  group('S-100 a wrist start announces its own shape', () {
    test('S-100 a wrist start sends its lifecycle, then its own snapshot', () async {
      final harness = _Harness();
      final engine = await harness.runningEngine();
      final live = await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );

      expect(harness.emitted.map((envelope) => envelope['type']), [
        'session_lifecycle',
        'session_snapshot',
      ], reason: 'the snapshot follows the lifecycle frame (D-91)');
      expect(
        harness.emitted.map((envelope) => envelope['messageId']).toSet(),
        hasLength(2),
        reason: 'two frames need two message ids',
      );
      expect(
        _asObject(harness.emitted.last['payload'])['sessionId'],
        live.sessionId,
        reason: 'the snapshot is about the session the wrist just started',
      );
    });
  });

  group('S-101 a wrist-added exercise is announced', () {
    test(
      'S-101 a wrist-added exercise arrives as a second snapshot with a moved revision',
      () async {
        final harness = _Harness();
        final engine = await harness.runningEngine();
        await engine.createSession(modality: null, exercises: const []);

        final first = _asObject(
          harness.emitted
              .firstWhere((envelope) => envelope['type'] == 'session_snapshot')['payload'],
        );
        expect(first['exercises'], isEmpty, reason: 'the fixture starts empty');

        await engine.insertExercise(_exercise('sx-c'));

        final snapshots = harness.emitted
            .where((envelope) => envelope['type'] == 'session_snapshot')
            .toList();
        expect(
          snapshots,
          hasLength(2),
          reason: 'the start and the add, and nothing else (D-91)',
        );
        final second = _asObject(snapshots.last['payload']);
        expect(
          [
            for (final slot in second['exercises']! as List)
              _asObject(slot)['sessionExerciseId'],
          ],
          ['sx-c'],
          reason: 'the second snapshot carries the ladder the wrist just built',
        );
        expect(
          second['revision'],
          greaterThan(first['revision']! as int),
          reason: 'a shape the wrist changed itself moves the revision (D-101)',
        );
      },
    );
  });

  group('S-104 the phone is never echoed', () {
    test('S-104 nothing from the phone is announced back', () async {
      final harness = _Harness();
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );
      await engine.appendObservation(_setEvent(harness.clock, entryId: 'e-1'));
      harness.emitted.clear();

      expect(
        await engine.applyMessage(
          _exercisePush(harness.sessionId, messageId: 'msg-push-1', slot: 'sx-row'),
        ),
        isTrue,
      );
      expect(
        await engine.applyMessage(
          _structureChange(
            harness.sessionId,
            changeId: 'chg-p-1',
            changes: [
              {'kind': 'delete_entry', 'entryId': 'e-1'},
            ],
          ),
        ),
        isTrue,
      );
      expect(
        await engine.applyMessage(
          _snapshotOf(harness.sessionId, messageId: 'msg-snap-1'),
        ),
        isTrue,
      );

      expect(
        harness.emitted,
        isEmpty,
        reason:
            'an edit the phone made is its own news: announcing it back would '
            'be noise (D-91)',
      );
    });
  });

  group('S-124 a deletion survives a wrist relaunch (TRAP 2)', () {
    test('S-124 the deleted set stays hidden across a restart', () async {
      final harness = _Harness();
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );
      await engine.applyMessage(
        _snapshot(
          harness.sessionId,
          messageId: 'msg-s124-1',
          revision: 1,
          entries: [_entry('entry-bench-1'), _entry('entry-bench-2')],
        ),
      );
      expect(
        await engine.applyMessage(
          _structureChange(
            harness.sessionId,
            changeId: 'del-entry-bench-1',
            changes: [
              {'kind': 'delete_entry', 'entryId': 'entry-bench-1'},
            ],
          ),
        ),
        isTrue,
      );
      expect(
        engine.entries.map((entry) => entry.entryId),
        ['entry-bench-2'],
        reason: 'S-124 the phone\'s deletion hides the set while the wrist runs',
      );

      final relaunched = await harness.runningEngine();

      expect(
        relaunched.entries.map((entry) => entry.entryId),
        ['entry-bench-2'],
        reason:
            'S-124 the lens is read back from the newest session row: a wrist '
            'relaunch does not resurrect the deleted set',
      );
      expect(
        relaunched.observations.map((entry) => entry.entryId),
        ['entry-bench-1', 'entry-bench-2'],
        reason: 'I-3 the row is still stored — the lens hides it, nothing deletes it',
      );
    });

    test('S-124 the lens rides on the rows written after it', () async {
      final harness = _Harness();
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );
      await engine.applyMessage(
        _snapshot(
          harness.sessionId,
          messageId: 'msg-s124-2',
          revision: 1,
          entries: [_entry('entry-bench-1'), _entry('entry-bench-2')],
        ),
      );
      await engine.applyMessage(
        _structureChange(
          harness.sessionId,
          changeId: 'del-entry-bench-1',
          changes: [
            {'kind': 'delete_entry', 'entryId': 'entry-bench-1'},
          ],
        ),
      );
      // An ordinary frame after the delete: the newest row must still know.
      await engine.applyMessage(
        _lifecycleOf(
          harness.sessionId,
          messageId: 'msg-life-s124',
          state: WatchLifecycleState.exerciseAdvanced,
          exerciseIndex: 0,
        ),
      );

      final relaunched = await harness.runningEngine();

      expect(
        relaunched.entries.map((entry) => entry.entryId),
        ['entry-bench-2'],
        reason:
            'S-124 the deletion is carried onto every later session row, so the '
            'newest one still speaks for it',
      );
    });
  });

  group('F1 a local transition keeps the deletion the phone sent', () {
    // The Dart twin funnels every session row through `_appendSessionRow`, which
    // writes the lens union; this pair is the parity guard for the Swift fix, so it
    // passes at base as well (review 1's F1 was Swift-only).
    test('F1 the set stays hidden when the wrist advances after the delete',
        () async {
      final harness = _Harness();
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench'), _exercise('sx-row')],
      );
      await engine.applyMessage(
        _snapshot(
          harness.sessionId,
          messageId: 'msg-f1-1',
          revision: 1,
          entries: [_entry('entry-bench-1'), _entry('entry-bench-2')],
        ),
      );
      await engine.applyMessage(
        _structureChange(
          harness.sessionId,
          changeId: 'del-entry-bench-1',
          changes: [
            {'kind': 'delete_entry', 'entryId': 'entry-bench-1'},
          ],
        ),
      );

      await engine.advanceExercise();

      final relaunched = await harness.runningEngine();

      expect(
        relaunched.session?.deletedEntryIds,
        ['entry-bench-1'],
        reason:
            'F1 the row a local transition writes carries the deletion the phone '
            'sent, so the newest row still speaks for it',
      );
      expect(
        relaunched.entries.map((entry) => entry.entryId),
        ['entry-bench-2'],
        reason: 'F1 a wrist advance after a delete does not resurrect the set',
      );
    });

    test('F1 the set stays hidden when the wrist finishes after the delete',
        () async {
      final harness = _Harness();
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );
      await engine.applyMessage(
        _snapshot(
          harness.sessionId,
          messageId: 'msg-f1-2',
          revision: 1,
          entries: [_entry('entry-bench-1'), _entry('entry-bench-2')],
        ),
      );
      await engine.applyMessage(
        _structureChange(
          harness.sessionId,
          changeId: 'del-entry-bench-1',
          changes: [
            {'kind': 'delete_entry', 'entryId': 'entry-bench-1'},
          ],
        ),
      );

      await engine.finishSession();

      final relaunched = await harness.runningEngine();

      expect(
        relaunched.session?.deletedEntryIds,
        ['entry-bench-1'],
        reason:
            'F1 the end row the wrist writes carries the deletion the phone sent',
      );
      final relaunchedIds =
          relaunched.entries.map((entry) => entry.entryId).toList();
      expect(
        relaunchedIds,
        contains('entry-bench-2'),
        reason:
            'F1 the set the phone kept is still there after the wrist finished',
      );
      expect(
        relaunchedIds,
        isNot(contains('entry-bench-1')),
        reason: 'F1 a wrist finish after a delete does not resurrect the set',
      );
    });
  });

  group('S-125 a re-created set under a reused number is not swallowed (TRAP 4)', () {
    test('S-125 the wrist shows the new set\'s own fields', () async {
      final harness = _Harness();
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );
      await engine.applyMessage(
        _snapshot(
          harness.sessionId,
          messageId: 'msg-s125-1',
          revision: 1,
          entries: [
            _entry('entry-bench-1', loadKg: 60, loggedAt: '2026-07-13T06:00:00Z'),
            _entry('entry-bench-2', loadKg: 60, loggedAt: '2026-07-13T06:01:00Z'),
          ],
        ),
      );
      expect(_shown(engine, 'entry-bench-2', 'loadKg'), 60);

      // The phone deletes the newest set of the slot and logs another one,
      // which its mint (highest number + 1) numbers `entry-bench-2` again —
      // this time a bodyweight set with no load and no reps.
      expect(
        await engine.applyMessage(
          _structureChange(
            harness.sessionId,
            changeId: 'del-entry-bench-2',
            changes: [
              {'kind': 'delete_entry', 'entryId': 'entry-bench-2'},
            ],
          ),
        ),
        isTrue,
      );
      expect(
        await engine.applyMessage(
          _snapshot(
            harness.sessionId,
            messageId: 'msg-s125-2',
            revision: 2,
            entries: [
              _entry(
                'entry-bench-1',
                loadKg: 60,
                loggedAt: '2026-07-13T06:00:00Z',
              ),
              {
                'entryId': 'entry-bench-2',
                'eventId': 'entry-bench-2',
                'kind': 'set',
                'loggedAt': '2026-07-13T06:05:00Z',
                'sessionExerciseId': 'sx-bench',
                'exerciseId': 'ex-sx-bench',
              },
            ],
          ),
        ),
        isTrue,
      );

      expect(
        engine.entries.map((entry) => entry.entryId),
        ['entry-bench-1', 'entry-bench-2'],
        reason:
            'S-125 the snapshot clears the tombstone for the id it carries '
            '(D-113.2), and the new set sorts by its own loggedAt',
      );
      expect(
        _shown(engine, 'entry-bench-2', 'loadKg'),
        isNull,
        reason:
            'S-125 a differing loggedAt replaces the held entry outright: the '
            'deleted set\'s load does not survive on the new one (D-113.3)',
      );
      expect(
        _shown(engine, 'entry-bench-2', 'reps'),
        isNull,
        reason: 'S-125 no field the phone did not send comes from the dead set',
      );
      expect(
        _shown(engine, 'entry-bench-1', 'loadKg'),
        60,
        reason: 'S-125 the entry the snapshot re-stated unchanged keeps its values',
      );
    });

    test('S-125 an id the wrist never held is shown when a snapshot carries it',
        () async {
      final harness = _Harness();
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );

      // The phone deletes an id this wrist has no row for: the frame names a
      // set that never reached it.
      expect(
        await engine.applyMessage(
          _structureChange(
            harness.sessionId,
            changeId: 'del-entry-bench-2',
            changes: [
              {'kind': 'delete_entry', 'entryId': 'entry-bench-2'},
            ],
          ),
        ),
        isTrue,
      );
      expect(
        engine.entries,
        isEmpty,
        reason: 'the fixture: nothing is stored under that id yet',
      );

      // The phone then re-states the id as a live set — the reused number.
      expect(
        await engine.applyMessage(
          _snapshot(
            harness.sessionId,
            messageId: 'msg-s125-3',
            revision: 2,
            entries: [_entry('entry-bench-2', loadKg: 40)],
          ),
        ),
        isTrue,
      );

      expect(
        engine.entries.map((entry) => entry.entryId),
        ['entry-bench-2'],
        reason:
            'S-125 a tombstone with no row behind it can never be answered '
            'for, so the snapshot that names the id shows it (D-113.2)',
      );
      expect(
        _shown(engine, 'entry-bench-2', 'loadKg'),
        40,
        reason: 'S-125 the entry shown is the phone\'s own, not a dead one',
      );
    });
  });

  group('S-126 a delete for another session, and a repeated frame', () {
    test('S-126 the foreign frame is refused and the repeat is a no-op', () async {
      final harness = _Harness();
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );
      await engine.applyMessage(
        _snapshot(
          harness.sessionId,
          messageId: 'msg-s126-1',
          revision: 1,
          entries: [_entry('entry-bench-1'), _entry('entry-bench-2')],
        ),
      );

      final before = await harness.store.readAll();
      expect(
        await engine.applyMessage(
          _structureChange(
            's-other',
            changeId: 'del-entry-bench-1',
            changes: [
              {'kind': 'delete_entry', 'entryId': 'entry-bench-1'},
            ],
          ),
        ),
        isFalse,
        reason: 'D-79 a delete naming another session is refused',
      );
      expect(
        (await harness.store.readAll()).sessions,
        hasLength(before.sessions.length),
      );

      final frame = _structureChange(
        harness.sessionId,
        changeId: 'del-entry-not-here',
        changes: [
          {'kind': 'delete_entry', 'entryId': 'entry-not-here'},
        ],
      );
      expect(await engine.applyMessage(frame), isTrue);
      final once = await harness.store.readAll();
      expect(
        await engine.applyMessage(frame),
        isFalse,
        reason: 'D-116 a frame re-delivered under the same changeId is a no-op',
      );
      final twice = await harness.store.readAll();

      expect(
        twice.sessions,
        hasLength(once.sessions.length),
        reason: 'S-126 the second delivery appends no row',
      );
      expect(
        engine.entries.map((entry) => entry.entryId),
        ['entry-bench-1', 'entry-bench-2'],
        reason: 'S-126 the held session is unchanged by either frame',
      );
    });
  });

  group('S-176 a refused start emits nothing', () {
    /// The S-176 fixture: a running engine whose first start mints `w1` and
    /// whose next would mint `w2`, so a second session is distinguishable from
    /// the session that should have been handed back.
    Future<WatchSessionEngine> startW1(_Harness harness) async {
      var records = 0;
      var sessions = 0;
      final engine = WatchSessionEngine(
        harness.store,
        onEmit: harness.emitted.add,
        validator: _validator(),
        clock: harness.clock.call,
        idFactory: () => 'rec-${++records}',
        sessionIdFactory: () => 'w${++sessions}',
      );
      await engine.restore();
      final held = await engine.createSession(
        modality: null,
        exercises: [_exercise('u-squat'), _exercise('u-press')],
      );
      expect(held.sessionId, 'w1', reason: 'the fixture starts w1');
      expect(held.recordId, 'rec-1', reason: 'the fixture appended one row');
      expect(
        harness.emitted.map((frame) => frame['type']),
        ['session_lifecycle', 'session_snapshot'],
        reason: 'the fixture emitted its started lifecycle and one snapshot',
      );
      return engine;
    }

    test('S-176 createSession on a live engine hands back w1, untouched', () async {
      final harness = _Harness();
      final engine = await startW1(harness);
      final framesBefore = [...harness.emitted];
      final rowsBefore = (await harness.store.readAll()).sessions;

      final returned = await engine.createSession(
        modality: null,
        exercises: [_exercise('u-row')],
      );

      expect(returned.sessionId, 'w1', reason: 'w2 never exists (D-177)');
      expect(returned.recordId, 'rec-1', reason: 'the held row comes back');
      expect(
        returned.exercises.map((slot) => slot['sessionExerciseId']),
        ['u-squat', 'u-press'],
        reason: "the refused start's exercises are absent (S-176)",
      );
      expect(
        harness.emitted,
        framesBefore,
        reason: 'no second started lifecycle, no snapshot (D-177)',
      );
      expect((await harness.store.readAll()).sessions, rowsBefore);
      expect(
        rowsBefore,
        hasLength(1),
        reason: 'the row store still holds exactly one row (S-176)',
      );
      expect(
        engine.session!.recordId,
        'rec-1',
        reason: 'the session getter still answers w1',
      );
    });

    test('S-176 an empty second start is refused the same way', () async {
      final harness = _Harness();
      final engine = await startW1(harness);
      final framesBefore = [...harness.emitted];

      final returned = await engine.createSession(modality: null);

      expect(returned.recordId, 'rec-1');
      expect(returned.exercises.map((slot) => slot['sessionExerciseId']), [
        'u-squat',
        'u-press',
      ]);
      expect(
        harness.emitted,
        framesBefore,
        reason: 'an empty start is still a start (D-177)',
      );
      expect(
        (await harness.store.readAll()).sessions,
        hasLength(1),
        reason: 'no second row',
      );
    });
  });

  group('S-212 the replay is the live end frame, not a new event', () {
    /// The S-212 fixture: a wrist holding `w9`, ended at 10:00 while the phone
    /// was out of reach, asked for its end again at 11:30.
    Future<
      ({_Harness harness, WatchSessionEngine engine, Map<String, Object?> live})
    >
    endedW9({bool abandon = false}) async {
      final harness = _Harness(sessionId: 'w9');
      final engine = await harness.runningEngine();
      harness.clock.now = DateTime.utc(2026, 10, 8, 10);
      final started = await engine.createSession(
        modality: null,
        exercises: [_exercise('u-squat')],
      );
      expect(started.sessionId, 'w9', reason: 'the fixture mints w9');
      harness.emitted.clear();

      final ended = abandon
          ? await engine.abandonSession()
          : await engine.finishSession();

      expect(ended.recordId, 'rec-2', reason: "the fixture's terminal row");
      expect(
        harness.emitted,
        hasLength(2),
        reason:
            'the fixture ends it once, live: the end observation, then the '
            'lifecycle the replay repeats',
      );
      return (harness: harness, engine: engine, live: harness.emitted.last);
    }

    test('S-212 the replay repeats the live frame field for field', () async {
      final ended = await endedW9();
      ended.harness.clock.now = DateTime.utc(2026, 10, 8, 11, 30);

      ended.engine.replaySessionEnd();

      expect(
        ended.harness.emitted,
        hasLength(3),
        reason: 'exactly one more frame (D-199)',
      );
      final replay = ended.harness.emitted.last;
      expect(
        replay,
        ended.live,
        reason: 'the frame the phone would have received live, to the byte',
      );
      expect(replay['messageId'], 'msg-rec-2', reason: 'the end row keys it');
      expect(
        replay['sentAt'],
        '2026-10-08T10:00:00.000Z',
        reason: "the end's instant, not the catch-up's",
      );
      expect(replay['sessionId'], 'w9');
      expect(replay['payload'], {
        'state': 'completed',
        'at': '2026-10-08T10:00:00.000Z',
      }, reason: 'the state and the moment the wrist ended it (D-199)');
      expect(ended.engine.session!.recordId, 'rec-2', reason: 'nothing appended');
      expect(
        (await ended.harness.store.readAll()).sessions,
        hasLength(2),
        reason: 'no row either — the replay mints nothing',
      );
    });

    test('S-212 an abandoned session replays the same way', () async {
      final ended = await endedW9(abandon: true);
      ended.harness.clock.now = DateTime.utc(2026, 10, 8, 11, 30);

      ended.engine.replaySessionEnd();

      expect(
        ended.harness.emitted,
        hasLength(3),
        reason: 'the end, the end\'s lifecycle, and the replay of it',
      );
      final replay = ended.harness.emitted.last;
      expect(replay, ended.live, reason: 'a given-up session replays as itself');
      expect(replay['messageId'], 'msg-rec-2');
      expect(replay['payload'], {
        'state': 'abandoned',
        'at': '2026-10-08T10:00:00.000Z',
      });
    });

    test('S-214 a session still running replays nothing', () async {
      final harness = _Harness(sessionId: 'w9');
      final engine = await harness.runningEngine();
      harness.clock.now = DateTime.utc(2026, 10, 8, 10);
      await engine.createSession(
        modality: null,
        exercises: [_exercise('u-squat')],
      );
      final frames = [...harness.emitted];

      engine.replaySessionEnd();

      expect(
        harness.emitted,
        frames,
        reason: 'a session in progress has no end to re-announce (D-199)',
      );
      expect(engine.session!.status, WatchSessionStatus.active);
    });

    test('S-214 a wrist with no session replays nothing', () async {
      final harness = _Harness(sessionId: 'w9');
      final engine = await harness.runningEngine();

      engine.replaySessionEnd();

      expect(harness.emitted, isEmpty, reason: 'there is nothing to end');
    });
  });

  group('S-320 the wrist\'s rest travels (S-332, S-333, S-334, S-336)', () {
    test('S-320 Next ends the rest and the window travels, once', () async {
      final harness = _Harness();
      final fixture = await _sessionWithOneSet(harness);
      final engine = fixture.engine;
      final t0 = harness.clock.now;
      await engine.startTimer(WatchTimerKind.rest);
      harness.emitted.clear();

      harness.clock.advance(const Duration(seconds: 70));
      await engine.stopTimer(kind: WatchTimerKind.rest);

      final rests = _emittedRests(harness);
      expect(rests, hasLength(1), reason: 'one rest ended, one event');
      final rest = rests.single;
      expect(rest['kind'], WatchObservationKind.rest);
      expect(rest['sessionExerciseId'], 'sx-bench');
      expect(rest['exerciseId'], 'ex-sx-bench');
      _expectRest(
        rest,
        startedAt: t0,
        endedAt: harness.clock.now,
        afterEntryId: fixture.entryId,
      );
      expect(
        rest['loggedAt'],
        rest['endedAt'],
        reason: 'the rest was written when it ended',
      );
      expect(
        harness.emitted.last['messageId'],
        'msg-${rest['eventId']}',
        reason: 'the message id follows the event id, as every frame does',
      );

      final row = engine.timerFor(WatchTimerKind.rest)!;
      expect(
        rest['eventId'],
        '${row.recordId}-rest',
        reason:
            'the id is derived from the row, so a re-send is the same event '
            '(D-224)',
      );
      expect(
        rest['eventId'],
        isNot(row.recordId),
        reason: "it can never collide with the row's own timer_state frame",
      );
      expect(
        engine.observations.last.kind,
        WatchObservationKind.rest,
        reason: 'the emission is a stored row, not a frame built at send time',
      );
      expect(
        _pendingRests(engine),
        hasLength(1),
        reason: 'the phone owes exactly one receipt for it',
      );
    });

    test('S-332 a second stop of the same rest sends nothing', () async {
      final harness = _Harness();
      final fixture = await _sessionWithOneSet(harness);
      final engine = fixture.engine;
      final t0 = harness.clock.now;
      await engine.startTimer(WatchTimerKind.rest);
      harness.emitted.clear();

      harness.clock.advance(const Duration(seconds: 70));
      await engine.stopTimer(kind: WatchTimerKind.rest);
      _expectRest(
        _emittedRests(harness).single,
        startedAt: t0,
        endedAt: t0.add(const Duration(seconds: 70)),
        afterEntryId: fixture.entryId,
      );

      harness.emitted.clear();
      await engine.stopTimer(kind: WatchTimerKind.rest);

      expect(
        _emittedRests(harness),
        isEmpty,
        reason: 'a rest that has already ended ends once',
      );
      expect(
        engine.observations.where(
          (row) => row.kind == WatchObservationKind.rest,
        ),
        hasLength(1),
        reason: 'and nothing was written a second time',
      );
      expect(
        (await harness.store.readAll()).timers.where(
          (row) => row.kind == WatchTimerKind.rest,
        ),
        hasLength(2),
        reason: 'the running row and the row that stopped it',
      );
    });

    test('S-333 a phone-sent stop emits nothing', () async {
      final harness = _Harness();
      final fixture = await _sessionWithOneSet(harness);
      final engine = fixture.engine;
      final sessionId = engine.session!.sessionId;

      // The phone owns this rest: it starts one at T0+5s and stops it at
      // T0+20s, and the wrist only mirrors both.
      await engine.startTimer(WatchTimerKind.rest);
      harness.clock.advance(const Duration(seconds: 5));
      await engine.applyMessage(
        _timerStateOf(
          sessionId,
          messageId: 'msg-phone-rest',
          sentAt: _iso(harness.clock.now),
          timers: {'rest': _runningRest(_iso(harness.clock.now))},
        ),
      );
      harness.emitted.clear();

      harness.clock.advance(const Duration(seconds: 15));
      await engine.applyMessage(
        _timerStateOf(
          sessionId,
          messageId: 'msg-phone-stop',
          sentAt: _iso(harness.clock.now),
          timers: const {'rest': null},
        ),
      );

      expect(
        _emittedRests(harness),
        isEmpty,
        reason: 'the phone ended it, so the wrist must not hand it back (D-219)',
      );
      expect(
        engine.timerFor(WatchTimerKind.rest)!.state,
        WatchTimerState.stopped,
        reason: 'the stop itself applied',
      );
      expect(
        engine.timerFor(WatchTimerKind.rest)!.stoppedAt,
        harness.clock.now,
        reason: 'at the instant the frame named',
      );
      expect(
        _pendingRests(engine),
        isEmpty,
        reason: 'a phone-authored ending owes the phone nothing',
      );
    });

    test('S-334 a rest with no entry to follow is not sent', () async {
      final harness = _Harness();
      final engine = await harness.runningEngine();
      harness.clock.advance(const Duration(seconds: 5));
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );
      await engine.startTimer(WatchTimerKind.rest);
      harness.emitted.clear();

      harness.clock.advance(const Duration(seconds: 35));
      await engine.stopTimer(kind: WatchTimerKind.rest);

      expect(
        _emittedRests(harness),
        isEmpty,
        reason: 'there is no effort entry for the rest to hang on',
      );
      expect(
        engine.timerFor(WatchTimerKind.rest)!.state,
        WatchTimerState.stopped,
        reason: 'the stop itself still happened: only the travel is skipped',
      );
      expect(
        WatchObservationKind.efforts,
        isNot(contains(WatchObservationKind.rest)),
        reason:
            'a rest records no work in a slot, so it is never an answer to '
            'D-221',
      );
    });

    test('S-336 a rest the phone started and the wrist ends still travels', () async {
      final harness = _Harness();
      final fixture = await _sessionWithOneSet(harness);
      final engine = fixture.engine;
      final sessionId = engine.session!.sessionId;
      final t0 = harness.clock.now;
      await engine.startTimer(WatchTimerKind.rest);

      // The phone's rest, started at T0+8s, arriving at T0+10s: the wrist's own
      // row is superseded by the row the phone owns.
      harness.clock.advance(const Duration(seconds: 10));
      await engine.applyMessage(
        _timerStateOf(
          sessionId,
          messageId: 'msg-phone-rest',
          sentAt: _iso(harness.clock.now),
          timers: {
            'rest': _runningRest(_iso(t0.add(const Duration(seconds: 8)))),
          },
        ),
      );
      harness.emitted.clear();

      harness.clock.advance(const Duration(seconds: 30));
      await engine.stopTimer(kind: WatchTimerKind.rest);

      final rests = _emittedRests(harness);
      expect(
        rests,
        hasLength(1),
        reason: 'the wrist ended it, so the wrist reports it',
      );
      _expectRest(
        rests.single,
        startedAt: t0.add(const Duration(seconds: 8)),
        endedAt: t0.add(const Duration(seconds: 40)),
        afterEntryId: fixture.entryId,
      );
    });
  });

  group('S-322 a rest cannot outlive the workout', () {
    test('S-322 a rest running at the end is emitted before the end', () async {
      final harness = _Harness();
      final fixture = await _sessionWithOneSet(harness);
      final engine = fixture.engine;
      final t0 = harness.clock.now;
      await engine.startTimer(WatchTimerKind.rest);

      harness.clock.advance(const Duration(seconds: 30));
      await engine.finishSession();

      final rests = _emittedRests(harness);
      expect(
        rests,
        hasLength(1),
        reason: 'a rest running at the end still travels',
      );
      _expectRest(
        rests.single,
        startedAt: t0,
        endedAt: t0.add(const Duration(seconds: 30)),
        afterEntryId: fixture.entryId,
      );
      expect(
        _emittedKinds(harness),
        ['set', 'rest', WatchObservationKind.sessionEnd],
        reason:
            'the rest travels after the set it followed, and the end the '
            'finish captured travels last (S-16001, D-16003)',
      );
      expect(
        engine.timerFor(WatchTimerKind.rest)!.state,
        WatchTimerState.stopped,
        reason: 'and it is over: no rest outlives the workout',
      );
      expect(engine.session!.status, WatchSessionStatus.completed);
      expect(
        engine.session!.exercises.map((slot) => slot['sessionExerciseId']),
        ['sx-bench'],
        reason:
            'the terminal row was built after the stop, so it still carries '
            'the slot the rest hung on',
      );

      final frames = [...harness.emitted];
      engine.replaySessionEnd();
      expect(
        _emittedRests(harness),
        hasLength(1),
        reason:
            'the rest is already stopped, so a replayed end emits no second '
            'one (S-332)',
      );
      expect(
        _emittedKinds(harness),
        ['set', 'rest', WatchObservationKind.sessionEnd],
        reason: 'and the replay added no observation',
      );
      expect(
        harness.emitted.length,
        greaterThan(frames.length),
        reason: 'the terminal frame itself is re-sent, as a replay means',
      );
    });
  });

  group('S-6006 a work timer says which exercise it is for', () {
    Map<String, Object?> lastTimerFrame(_Harness harness) =>
        harness.emitted.lastWhere(
          (envelope) => envelope['type'] == 'timer_state',
        );

    Map<String, Object?> timersOf(Map<String, Object?> frame) =>
        _asObject(_asObject(frame['payload'])['timers']!);

    test(
      'S-6006 a work timer started with a slot names it on its own frame',
      () async {
        final harness = _Harness();
        final engine = await harness.runningEngine();
        await engine.createSession(
          modality: 'cardio_endurance',
          exercises: [_exercise('sx-run')],
        );

        await engine.startTimer(
          WatchTimerKind.elapsed,
          sessionExerciseId: 'sx-run',
        );

        final frame = lastTimerFrame(harness);
        final elapsed = _asObject(timersOf(frame)[WatchTimerKind.elapsed]!);
        expect(elapsed['sessionExerciseId'], 'sx-run');
        expect(
          loadProtocolValidator().validateEnvelope(frame),
          isEmpty,
          reason: 'the slot is a field the wire admits (S-6001)',
        );
      },
    );

    test('S-6006 a rest names none, whatever it was started with', () async {
      final harness = _Harness();
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );

      await engine.startTimer(
        WatchTimerKind.rest,
        sessionExerciseId: 'sx-run',
      );

      final rest = _asObject(
        timersOf(lastTimerFrame(harness))[WatchTimerKind.rest]!,
      );
      expect(
        rest.containsKey('sessionExerciseId'),
        isFalse,
        reason: 'a rest belongs to no slot (D-6)',
      );
      expect(
        loadProtocolValidator().validateEnvelope(lastTimerFrame(harness)),
        isEmpty,
      );
    });

    test('S-6006 a timer row keeps its slot across the store', () async {
      final harness = _Harness();
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: 'cardio_endurance',
        exercises: [_exercise('sx-run')],
      );

      await engine.startTimer(
        WatchTimerKind.elapsed,
        sessionExerciseId: 'sx-run',
      );

      final relaunched = await harness.runningEngine();
      expect(
        relaunched.timerFor(WatchTimerKind.elapsed)!.sessionExerciseId,
        'sx-run',
        reason: 'the slot is part of the stored row, not of the frame only',
      );
    });

    test('S-6006 a stored timer row restores its slot through JSON', () {
      final row = WatchTimerRecord(
        recordId: 'rec-slot',
        sessionId: 's-watch-1',
        recordedAt: DateTime.utc(2026, 7, 13, 6),
        kind: WatchTimerKind.elapsed,
        startedAt: DateTime.utc(2026, 7, 13, 6, 1),
        sessionExerciseId: 'sx-run',
        sequence: 3,
      );

      final restored = WatchTimerRecord.fromJson(row.toJson());
      expect(
        restored.sessionExerciseId,
        'sx-run',
        reason:
            'the slot travels in the row itself: a store that re-reads JSON '
            'must not drop it',
      );
      expect(restored.recordId, 'rec-slot');
      expect(restored.startedAt, row.startedAt);

      final older = WatchTimerRecord.fromJson({
        'recordId': 'rec-old',
        'sessionId': 's-watch-1',
        'recordedAt': '2026-07-13T06:00:00Z',
        'sequence': 1,
        'kind': WatchTimerKind.elapsed,
        'startedAt': '2026-07-13T06:00:00Z',
        'accumulatedPauseMs': 0,
      });
      expect(
        older.sessionExerciseId,
        isNull,
        reason: 'a row whose JSON carries no slot restores with none',
      );
    });

    test('S-6006 a row written without the slot restores with none', () {
      final row = WatchTimerRecord.fromJson({
        'recordId': 'rec-old',
        'sessionId': 's-watch-1',
        'recordedAt': '2026-07-13T06:00:00Z',
        'sequence': 1,
        'kind': WatchTimerKind.elapsed,
        'startedAt': '2026-07-13T06:00:00Z',
        'accumulatedPauseMs': 0,
      });

      expect(
        row.sessionExerciseId,
        isNull,
        reason: 'a row from an older build carries no slot',
      );
    });

    test('S-6006 a stopped row keeps the slot of the row it copies', () async {
      final harness = _Harness();
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: 'cardio_endurance',
        exercises: [_exercise('sx-run')],
      );

      await engine.startTimer(
        WatchTimerKind.elapsed,
        sessionExerciseId: 'sx-run',
      );
      harness.clock.advance(const Duration(seconds: 30));
      await engine.stopTimer(kind: WatchTimerKind.elapsed);

      final stopped = engine.timerFor(WatchTimerKind.elapsed)!;
      expect(stopped.state, WatchTimerState.stopped);
      expect(
        stopped.sessionExerciseId,
        'sx-run',
        reason: 'the ending is a row copied from the start, not a new timer',
      );
    });
  });

  group('S-14601 a stale started cannot reopen a finished workout', () {
    test('S-14601 the ending stands and the later start adds no row', () async {
      final harness = _Harness(sessionId: 's-w1');
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );
      harness.clock.now = DateTime.utc(2026, 7, 13, 6, 10);
      await engine.applyMessage(
        _lifecycleOf(
          's-w1',
          messageId: 'msg-completed',
          state: WatchLifecycleState.completed,
        ),
      );
      final endedAt = engine.session!.recordedAt;
      final rows = (await harness.store.readAll()).sessions.length;

      final applied = await engine.applyMessage(
        _lifecycleOf(
          's-w1',
          messageId: 'msg-stale-start',
          state: WatchLifecycleState.started,
          sentAt: '2026-07-13T06:20:00Z',
        ),
      );

      expect(
        applied,
        isFalse,
        reason: 'a start for an ended session changes nothing (D-14601)',
      );
      expect(engine.session!.status, WatchSessionStatus.completed);
      expect(
        engine.session!.recordedAt,
        endedAt,
        reason: "the first ending's instant stands",
      );
      expect(
        (await harness.store.readAll()).sessions,
        hasLength(rows),
        reason: 'no row and no second end (D-14602)',
      );
      final relaunched = await harness.runningEngine();
      expect(
        relaunched.session!.status,
        WatchSessionStatus.completed,
        reason: 'the stale start was never stored, so a relaunch sees it too',
      );
    });
  });

  group('S-14602 an active snapshot cannot reopen a finished workout', () {
    test('S-14602 the wrist keeps its end, merges the late set, starts no '
        'timer', () async {
      final harness = _Harness(sessionId: 's-w1');
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );
      harness.clock.now = DateTime.utc(2026, 7, 13, 6, 10);
      await engine.finishSession();
      final endedAt = engine.session!.recordedAt;

      final applied = await engine.applyMessage(
        _snapshotOf(
          's-w1',
          messageId: 'msg-phone-active',
          sentAt: '2026-07-13T06:20:00Z',
          entries: [_entry('entry-late')],
          timers: {'rest': _runningRest('2026-07-13T06:19:00Z')},
        ),
      );

      expect(
        applied,
        isTrue,
        reason: 'the snapshot still carries entries, so it is not refused (O-4)',
      );
      expect(
        engine.session!.status,
        WatchSessionStatus.completed,
        reason: 'an active snapshot never reopens a terminal one (D-14604)',
      );
      expect(
        engine.session!.recordedAt,
        endedAt,
        reason: 'and it moves no end',
      );
      expect(
        engine.entries.map((entry) => entry.entryId),
        contains('entry-late'),
        reason: 'the late set is merged (D-14605)',
      );
      expect(
        engine.timerFor(WatchTimerKind.rest),
        isNull,
        reason: 'no timer starts on a session that has ended (D-14604)',
      );

      final relaunched = await harness.runningEngine();
      expect(
        relaunched.session!.status,
        WatchSessionStatus.completed,
        reason: 'and the row the wrist stored says so after a relaunch',
      );
      expect(relaunched.timerFor(WatchTimerKind.rest), isNull);
    });
  });

  group('S-14603 an end stops the rest timer on the wrist', () {
    test('S-14603 the applied end stops every timer, once', () async {
      final harness = _Harness(sessionId: 's-w1');
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );
      await engine.applyMessage(
        _timerStateOf(
          's-w1',
          messageId: 'msg-phone-rest',
          timers: {'rest': _runningRest('2026-07-13T06:05:00Z')},
        ),
      );
      expect(
        engine.timerFor(WatchTimerKind.rest)!.state,
        WatchTimerState.running,
        reason: 'the fixture starts from a mirrored rest',
      );

      final abandon = _lifecycleOf(
        's-w1',
        messageId: 'msg-phone-abandon',
        state: WatchLifecycleState.abandoned,
        sentAt: '2026-07-13T06:10:00Z',
      );
      await engine.applyMessage(abandon);

      expect(engine.session!.status, WatchSessionStatus.abandoned);
      expect(
        engine.timerFor(WatchTimerKind.rest)!.state,
        WatchTimerState.stopped,
        reason: 'an end stops the session\'s timers (D-14603a)',
      );
      expect(
        engine.timerFor(WatchTimerKind.rest)!.recordId,
        'tms-msg-phone-abandon-rest',
        reason: 'the stop is keyed by the message that named it, so a re-send '
            'is the same stop',
      );
      final rows = (await harness.store.readAll()).timers.length;

      await engine.applyMessage(abandon);

      expect(
        (await harness.store.readAll()).timers,
        hasLength(rows),
        reason: 'a redelivered end stops nothing a second time',
      );
      expect(
        engine.timerFor(WatchTimerKind.rest)!.state,
        WatchTimerState.stopped,
      );
    });
  });

  group('S-14605 an ended session is never reported active again', () {
    test("S-14605 the wrist's own finish cannot upgrade a discard", () async {
      final harness = _Harness(sessionId: 's-w1');
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );
      await engine.appendObservation(
        _setEvent(harness.clock, entryId: 'entry-1'),
      );
      await engine.applyMessage(
        _lifecycleOf(
          's-w1',
          messageId: 'msg-phone-abandon',
          state: WatchLifecycleState.abandoned,
          sentAt: '2026-07-13T06:10:00Z',
        ),
      );
      final endedAt = engine.session!.recordedAt;
      final entries = engine.observations.map((row) => row.entryId).toList();
      final rows = (await harness.store.readAll()).sessions.length;

      final returned = await engine.finishSession();

      expect(returned.status, WatchSessionStatus.abandoned);
      expect(engine.session!.status, WatchSessionStatus.abandoned);
      expect(
        engine.session!.recordedAt,
        endedAt,
        reason: "the discard's instant stands: it was the first ending",
      );
      expect(
        engine.observations.map((row) => row.entryId),
        entries,
        reason: 'and the held set is untouched',
      );
      final stored = (await harness.store.readAll()).sessions;
      expect(stored, hasLength(rows), reason: 'no row was appended');
      expect(
        stored.where((row) => row.status == WatchSessionStatus.completed),
        isEmpty,
        reason: 'a discard can never be reported as a completion (D-14601)',
      );
    });
  });

  group('S-14512 two endings at the same instant agree', () {
    test('S-14512 a phone completion replaces a wrist discard at the tie',
        () async {
      final harness = _Harness(sessionId: 's-w1');
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );
      await engine.abandonSession();
      expect(engine.session!.status, WatchSessionStatus.abandoned);
      final instant = _iso(harness.clock.now);

      final applied = await engine.applyMessage(
        _lifecycleOf(
          's-w1',
          messageId: 'msg-phone-end',
          state: WatchLifecycleState.completed,
          sentAt: instant,
          at: instant,
        ),
      );

      expect(applied, isTrue, reason: 'the tie-break applies the completion');
      expect(
        engine.session!.status,
        WatchSessionStatus.completed,
        reason: 'on an equal end instant completed wins (D-14601 as amended), '
            'so the wrist shows what the phone finished (S-14512)',
      );
    });

    test('S-14512 a phone discard does not replace a wrist completion', () async {
      final harness = _Harness(sessionId: 's-w1');
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );
      await engine.finishSession();
      expect(engine.session!.status, WatchSessionStatus.completed);
      final instant = _iso(harness.clock.now);

      final applied = await engine.applyMessage(
        _lifecycleOf(
          's-w1',
          messageId: 'msg-phone-discard',
          state: WatchLifecycleState.abandoned,
          sentAt: instant,
          at: instant,
        ),
      );

      expect(applied, isFalse, reason: 'the tie is the completion\'s');
      expect(
        engine.session!.status,
        WatchSessionStatus.completed,
        reason: 'a finished workout is never deleted on a tie (D-14601 as '
            'amended)',
      );
    });
    test('S-14641 a later phone completion loses to the wrist\'s discard', () async {
      final harness = _Harness(sessionId: 's-w1');
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );
      await engine.abandonSession();
      expect(engine.session!.status, WatchSessionStatus.abandoned);
      final discardedAt = engine.session!.recordedAt;
      harness.clock.advance(const Duration(minutes: 30));

      final applied = await engine.applyMessage(
        _lifecycleOf(
          's-w1',
          messageId: 'msg-phone-end',
          state: WatchLifecycleState.completed,
          sentAt: _iso(harness.clock.now),
          at: _iso(harness.clock.now),
        ),
      );

      expect(applied, isFalse, reason: 'a later end loses (D-14630)');
      expect(
        engine.session!.status,
        WatchSessionStatus.abandoned,
        reason: 'the earlier end instant wins whether it is the discard or '
            'the finish (D-14630); this is A-146-15\'s interim, superseded',
      );
      expect(
        engine.session!.recordedAt,
        discardedAt,
        reason: 'the ending that stands keeps its own instant',
      );
    });
  });

  group('S-14640 an earlier discard replaces the twin\'s completed', () {
    test('S-14640 the held completion flips to the earlier abandon, and later '
        'frames change nothing', () async {
      final harness = _Harness(sessionId: 's-w1');
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );
      await engine.appendObservation(_setEvent(harness.clock, entryId: 'e-1'));

      // The phone's finish is t2; the wrist's discard is t1, half a minute
      // earlier, and it stayed on the wrist while the link was down.
      harness.clock.advance(const Duration(minutes: 1));
      final t2 = harness.clock.now;
      await engine.finishSession();
      expect(engine.session!.status, WatchSessionStatus.completed);
      expect(engine.session!.recordedAt, t2);
      final t1 = t2.subtract(const Duration(seconds: 30));

      final applied = await engine.applyMessage(
        _lifecycleOf(
          's-w1',
          messageId: 'msg-wrist-discard',
          state: WatchLifecycleState.abandoned,
          sentAt: _iso(t2),
          at: _iso(t1),
        ),
      );

      expect(applied, isTrue, reason: 'the earlier ending replaces the later');
      expect(
        engine.session!.status,
        WatchSessionStatus.abandoned,
        reason: 'a discard stamped before the finish is the ending that was '
            'always the truth (D-14630)',
      );
      expect(
        engine.session!.recordedAt,
        t1,
        reason: 'the ending row records the moment it claims',
      );
      expect(
        engine.entries.map((entry) => entry.entryId),
        ['e-1', 'end-s-w1'],
        reason: 'an ending never drops a logged set, and adds the end it '
            'captured as an entry of its own (S-16005)',
      );
      expect(
        engine.timerFor(WatchTimerKind.round),
        isNull,
        reason: 'an end stops every timer of the session',
      );

      // A stale start and an active snapshot arrive afterwards: neither
      // returns a terminal session to `active`.
      harness.clock.advance(const Duration(minutes: 1));
      expect(
        await engine.applyMessage(
          _lifecycleOf(
            's-w1',
            messageId: 'msg-stale-start',
            state: WatchLifecycleState.started,
            sentAt: _iso(harness.clock.now),
            at: _iso(harness.clock.now),
          ),
        ),
        isFalse,
      );
      harness.clock.advance(const Duration(minutes: 1));
      await engine.applyMessage(
        _snapshotOf(
          's-w1',
          messageId: 'msg-stale-snapshot',
          sentAt: _iso(harness.clock.now),
          entries: [_entry('e-1')],
        ),
      );
      expect(engine.session!.status, WatchSessionStatus.abandoned);
      expect(engine.session!.recordedAt, t1);
      expect(engine.timerFor(WatchTimerKind.round), isNull);
      expect(engine.entries.map((entry) => entry.entryId), [
        'e-1',
        'end-s-w1',
      ], reason: 'and nothing drops the end either');
    });

    test('S-14641 both arrival orders converge on the same ending', () async {
      Future<(String, DateTime)> ending({
        required bool discardFirst,
      }) async {
        final harness = _Harness(sessionId: 's-w1');
        final engine = await harness.runningEngine();
        await engine.createSession(
          modality: null,
          exercises: [_exercise('sx-bench')],
        );
        harness.clock.advance(const Duration(minutes: 1));
        final t1 = harness.clock.now;

        if (discardFirst) {
          await engine.abandonSession();
          harness.clock.advance(const Duration(seconds: 30));
          final t2 = harness.clock.now;
          await engine.applyMessage(
            _lifecycleOf(
              's-w1',
              messageId: 'msg-late-finish',
              state: WatchLifecycleState.completed,
              sentAt: _iso(t2),
              at: _iso(t2),
            ),
          );
        } else {
          harness.clock.advance(const Duration(seconds: 30));
          final t2 = harness.clock.now;
          await engine.finishSession();
          await engine.applyMessage(
            _lifecycleOf(
              's-w1',
              messageId: 'msg-late-discard',
              state: WatchLifecycleState.abandoned,
              sentAt: _iso(t2),
              at: _iso(t1),
            ),
          );
        }
        return (engine.session!.status, engine.session!.recordedAt);
      }

      // The wrist's abandon lands on its own clock in both orders; the phone's
      // finish is `t2` whatever order the frames arrived in.
      final discardFirst = await ending(discardFirst: true);
      final finishFirst = await ending(discardFirst: false);

      expect(discardFirst.$1, WatchSessionStatus.abandoned);
      expect(
        finishFirst.$1,
        discardFirst.$1,
        reason: 'the arrival order does not decide the ending (D-14630)',
      );
      expect(
        finishFirst.$2,
        discardFirst.$2,
        reason: 'both orders keep the same ending instant',
      );
    });
  });

  // Plan 154 (D-15403) — the same tolerance the phone bridge uses, on both of
  // the twin's earlier-end sites. Two ends within `kEndSkewToleranceMs` are the
  // same instant, so D-14601's tie-break applies; only a terminal state earlier
  // by MORE than the tolerance replaces the held ending (D-14630).
  group('D-15403 the twin treats a near-tie as the same instant', () {
    /// A wrist session the phone has already ended with a discard, and the
    /// instant it ended at.
    Future<(_Harness, WatchSessionEngine, DateTime)> discarded() async {
      final harness = _Harness(sessionId: 's-w1');
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );
      await engine.applyMessage(
        _lifecycleOf(
          's-w1',
          messageId: 'msg-wrist-discard',
          state: WatchLifecycleState.abandoned,
          sentAt: '2026-07-13T06:10:00Z',
        ),
      );
      expect(engine.session!.status, WatchSessionStatus.abandoned);
      return (harness, engine, engine.session!.recordedAt);
    }

    test('S-15408 a completion inside the tolerance is the same instant '
        '(lifecycle)', () async {
      final (harness, engine, held) = await discarded();
      final late = held.add(const Duration(seconds: 1));

      final applied = await engine.applyMessage(
        _lifecycleOf(
          's-w1',
          messageId: 'msg-phone-finish',
          state: WatchLifecycleState.completed,
          sentAt: _iso(late),
          at: _iso(late),
        ),
      );

      expect(
        applied,
        isTrue,
        reason: 'S-15408 1 s between two end stamps is skew: the ends are '
            'the same instant, so the tie-break decides',
      );
      expect(
        engine.session!.status,
        WatchSessionStatus.completed,
        reason: 'S-15408 and the tie-break is completed\'s (D-14601) — the '
            'phone shows the finished workout the phone recorded',
      );
      expect(
        engine.session!.recordedAt,
        late,
        reason: 'S-15408 the ending row records the moment it claims',
      );
      expect(harness.clock.now.isAfter(late), isFalse);
    });

    test('S-15408 a completion exactly at the tolerance is the same instant',
        () async {
      final (_, engine, held) = await discarded();
      final late = held.add(const Duration(milliseconds: 2000));

      await engine.applyMessage(
        _lifecycleOf(
          's-w1',
          messageId: 'msg-phone-finish',
          state: WatchLifecycleState.completed,
          sentAt: _iso(late),
          at: _iso(late),
        ),
      );

      expect(
        engine.session!.status,
        WatchSessionStatus.completed,
        reason: 'S-15408 the tolerance is inclusive of two seconds (D-15403)',
      );
    });

    test('S-15408 a completion beyond the tolerance loses to the held discard',
        () async {
      final (_, engine, held) = await discarded();
      final late = held.add(const Duration(seconds: 3));

      final applied = await engine.applyMessage(
        _lifecycleOf(
          's-w1',
          messageId: 'msg-phone-finish',
          state: WatchLifecycleState.completed,
          sentAt: _iso(late),
          at: _iso(late),
        ),
      );

      expect(applied, isFalse, reason: 'a later end loses (D-14630)');
      expect(
        engine.session!.status,
        WatchSessionStatus.abandoned,
        reason: 'S-15408 3 s is a decision: the earlier end stands',
      );
      expect(engine.session!.recordedAt, held);
    });

    test('S-15408 a discard one second before a finished snapshot is the same '
        'instant (snapshot)', () async {
      final harness = _Harness(sessionId: 's-w1');
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );
      harness.clock.now = DateTime.utc(2026, 7, 13, 6, 10);
      await engine.finishSession();
      final held = engine.session!.recordedAt;
      final earlier = held.subtract(const Duration(seconds: 1));

      await engine.applyMessage(
        _snapshotOf(
          's-w1',
          messageId: 'msg-phone-discard',
          status: WatchSessionStatus.abandoned,
          sentAt: _iso(earlier),
        ),
      );

      expect(
        engine.session!.status,
        WatchSessionStatus.completed,
        reason: 'S-15408 a snapshot one second earlier is the same instant, so '
            'the tie-break keeps the completion — a finished workout is not '
            'deleted by a stamp the two clocks could not have told apart',
      );
      expect(engine.session!.recordedAt, held);
    });

    test('S-15408 a discard three seconds before a finished snapshot is the '
        'earlier end (snapshot)', () async {
      final harness = _Harness(sessionId: 's-w1');
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );
      harness.clock.now = DateTime.utc(2026, 7, 13, 6, 10);
      await engine.finishSession();
      final held = engine.session!.recordedAt;
      final earlier = held.subtract(const Duration(seconds: 3));

      await engine.applyMessage(
        _snapshotOf(
          's-w1',
          messageId: 'msg-phone-discard',
          status: WatchSessionStatus.abandoned,
          sentAt: _iso(earlier),
        ),
      );

      expect(
        engine.session!.status,
        WatchSessionStatus.abandoned,
        reason: 'S-15408 beyond the tolerance the earlier end wins (D-14630)',
      );
      expect(engine.session!.recordedAt, earlier);
    });
  });

  // Plan 154 follow-up (S-15411): the tolerance applies between a finish and a
  // discard only. Two ends of the SAME status compare exactly, so an end a
  // fraction of a second later never wins on a random messageId (the harness
  // trace S-14502 went flaky when it did).
  group('S-15411 two ends of the same status compare exactly', () {
    Future<(WatchSessionEngine, DateTime)> finished() async {
      final harness = _Harness(sessionId: 's-w1');
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );
      await engine.applyMessage(
        _lifecycleOf(
          's-w1',
          messageId: 'msg-m',
          state: WatchLifecycleState.completed,
          sentAt: '2026-07-13T06:10:00Z',
          at: '2026-07-13T06:10:00Z',
        ),
      );
      expect(engine.session!.status, WatchSessionStatus.completed);
      return (engine, engine.session!.recordedAt);
    }

    test('S-15411 a later completion with a smaller messageId does not '
        'replace the held one', () async {
      final (engine, held) = await finished();
      final later = held.add(const Duration(seconds: 1));

      final applied = await engine.applyMessage(
        _lifecycleOf(
          's-w1',
          messageId: 'msg-a',
          state: WatchLifecycleState.completed,
          sentAt: _iso(later),
          at: _iso(later),
        ),
      );

      expect(applied, isFalse, reason: 'S-15411 a later end is refused whole');
      expect(
        engine.session!.recordedAt,
        held,
        reason: 'S-15411 the held end stands whatever the ids sort like',
      );
    });

    test('S-15411 an earlier completion with a larger messageId replaces the '
        'held one', () async {
      final (engine, held) = await finished();
      final earlier = held.subtract(const Duration(seconds: 1));

      final applied = await engine.applyMessage(
        _lifecycleOf(
          's-w1',
          messageId: 'msg-z',
          state: WatchLifecycleState.completed,
          sentAt: _iso(earlier),
          at: _iso(earlier),
        ),
      );

      expect(applied, isTrue);
      expect(
        engine.session!.recordedAt,
        earlier,
        reason: 'S-15411 the earlier of two same-status ends wins, as before '
            'the tolerance',
      );
    });
  });

  // Plan 160 (D-16002, D-16003, D-16005): the twin captures the `session_end`
  // Swift captures, at the same three sites, before the row that records the
  // status — so the wrist's own finished workout reaches the phone.
  group('plan 160 the twin\'s session_end', () {
    /// The `session_end` rows the store holds, in append order.
    Future<List<WatchObservationRecord>> storedEnds(_Harness harness) async => [
      for (final row in (await harness.store.readAll()).observations)
        if (row.kind == WatchObservationKind.sessionEnd) row,
    ];

    /// The `session_end` events that have travelled, in order.
    List<Map<String, Object?>> emittedEnds(_Harness harness) => [
      for (final event in _emittedObservations(harness))
        if (event['kind'] == WatchObservationKind.sessionEnd) event,
    ];

    /// The one `observations_up` frame that carries [entryId].
    Map<String, Object?> frameCarrying(_Harness harness, String entryId) =>
        harness.emitted.singleWhere(
          (frame) =>
              frame['type'] == 'observations_up' &&
              _eventsOf(
                frame,
              ).any((event) => event['entryId'] == entryId),
        );

    /// A started wrist-owned session with one set logged a minute in, ended at
    /// T+600 s — S-16001's fixture.
    Future<({_Harness harness, WatchSessionEngine engine, DateTime started})>
    wristSessionToEnd() async {
      final harness = _Harness();
      final engine = await harness.runningEngine();
      final started = harness.clock.now;
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );
      harness.clock.advance(const Duration(seconds: 60));
      await engine.appendObservation(
        _setEvent(harness.clock, entryId: 'entry-1'),
      );
      harness.clock.advance(const Duration(minutes: 9));
      return (harness: harness, engine: engine, started: started);
    }

    test('S-16001 the wrist\'s own finish captures its end before the '
        'terminal row', () async {
      final fixture = await wristSessionToEnd();
      final harness = fixture.harness;
      final engine = fixture.engine;
      final sessionId = engine.session!.sessionId;
      final endedAt = harness.clock.now;

      final terminal = await engine.finishSession();

      expect(terminal.status, WatchSessionStatus.completed);
      final ends = await storedEnds(harness);
      expect(ends, hasLength(1), reason: 'S-16001 the finish stores one end');
      final end = ends.single;
      expect(
        end.recordId,
        WatchSessionCapture.sessionEndId(sessionId),
        reason: 'D-16003 the id is the session\'s, as on Swift',
      );
      expect(end.sessionId, sessionId);
      expect(
        end.payload,
        {
          'entryId': 'end-$sessionId',
          'eventId': 'end-$sessionId',
          'kind': WatchObservationKind.sessionEnd,
          'loggedAt': utcIso(endedAt),
          'startedAt': utcIso(fixture.started),
          'endedAt': utcIso(endedAt),
          'status': WatchSessionStatus.completed,
        },
        reason:
            'S-16001 the end names when the session ran and how it ended, and '
            'carries neither `followed` (the wrist created it) nor `modality` '
            '(there is none) nor a summary the twin never measured (AL-1)',
      );

      final contents = await harness.store.readAll();
      expect(
        end.sequence,
        lessThan(contents.sessions.last.sequence),
        reason:
            'D-16002 the end is stored before the row that records the '
            'status, so a kill in between leaves it owed rather than lost',
      );

      final frame = frameCarrying(harness, 'end-$sessionId');
      expect(frame['sessionId'], sessionId);
      expect(frame['messageId'], 'msg-end-$sessionId');
      expect(
        _validator().validateEnvelope(frame),
        isEmpty,
        reason: 'S-16001 the real validator accepts the frame that travelled',
      );

      final pending = [
        for (final envelope in engine.pendingObservations())
          ..._eventsOf(envelope),
      ];
      expect(
        pending.map((event) => event['entryId']),
        contains('end-$sessionId'),
        reason: 'D-16009 the end is owed until the phone acknowledges it',
      );
    });

    test('S-16002 the wrist\'s own discard captures its end', () async {
      final fixture = await wristSessionToEnd();
      final harness = fixture.harness;
      final engine = fixture.engine;
      final sessionId = engine.session!.sessionId;
      final endedAt = harness.clock.now;

      await engine.abandonSession();

      final ends = await storedEnds(harness);
      expect(ends, hasLength(1), reason: 'S-16002 a discard stores one end');
      expect(
        ends.single.payload,
        {
          'entryId': 'end-$sessionId',
          'eventId': 'end-$sessionId',
          'kind': WatchObservationKind.sessionEnd,
          'loggedAt': utcIso(endedAt),
          'startedAt': utcIso(fixture.started),
          'endedAt': utcIso(endedAt),
          'status': WatchSessionStatus.abandoned,
        },
        reason: 'S-16002 the same shape, saying how it really ended',
      );
      expect(
        emittedEnds(harness).single['status'],
        WatchSessionStatus.abandoned,
      );
    });

    test('S-16003 a second wrist finish stores and emits no second end', () async {
      final fixture = await wristSessionToEnd();
      final harness = fixture.harness;
      final engine = fixture.engine;
      await engine.finishSession();
      final first = (await storedEnds(harness)).single.payload;
      final rowsBefore = (await harness.store.readAll()).sessions.length;
      final emissionsBefore = emittedEnds(harness).length;

      harness.clock.advance(const Duration(minutes: 5));
      final returned = await engine.finishSession();

      expect(
        returned.status,
        WatchSessionStatus.completed,
        reason: 'D-14602 an ended session stays ended',
      );
      final ends = await storedEnds(harness);
      expect(ends, hasLength(1), reason: 'S-16003 one end per session');
      expect(
        ends.single.payload,
        first,
        reason: 'D-16004 the id is the session\'s, so the first end stands',
      );
      expect(
        emittedEnds(harness),
        hasLength(emissionsBefore),
        reason: 'S-16003 and nothing is emitted a second time',
      );
      expect(
        (await harness.store.readAll()).sessions,
        hasLength(rowsBefore),
        reason: 'S-16003 no row is appended for the second finish',
      );
    });

    test('S-16003 a wrist finish after the phone\'s end keeps that end', () async {
      final harness = _Harness(sessionId: 's-w1');
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );
      await engine.applyMessage(
        _lifecycleOf(
          's-w1',
          messageId: 'msg-phone-end',
          state: WatchLifecycleState.completed,
          sentAt: '2026-07-13T06:05:00Z',
          at: '2026-07-13T06:05:00Z',
        ),
      );
      final phoneEnd = (await storedEnds(harness)).single.payload;
      final rowsBefore = (await harness.store.readAll()).sessions.length;

      harness.clock.advance(const Duration(minutes: 5));
      await engine.finishSession();

      final ends = await storedEnds(harness);
      expect(
        ends,
        hasLength(1),
        reason: 'S-16003 the end the phone named is the one end this session has',
      );
      expect(ends.single.payload, phoneEnd);
      expect(
        (await harness.store.readAll()).sessions,
        hasLength(rowsBefore),
        reason: 'S-16003 and the wrist appends no row of its own',
      );
    });

    test('S-16004 a phone snapshot that ends the session captures its end', () async {
      final harness = _Harness();
      final engine = await harness.runningEngine();
      final startedAt = DateTime.utc(2026, 7, 13, 6, 5);
      await engine.applyMessage(
        _snapshotOf(
          's-w1',
          messageId: 'msg-snap-1',
          sentAt: '2026-07-13T06:10:00Z',
          entries: [_entry('entry-1', loggedAt: '2026-07-13T06:05:00Z')],
        ),
      );
      harness.clock.now = DateTime.utc(2026, 7, 13, 6, 20);
      final endedAt = harness.clock.now;

      await engine.applyMessage(
        _snapshotOf(
          's-w1',
          messageId: 'msg-snap-2',
          status: WatchSessionStatus.completed,
          sentAt: utcIso(endedAt),
          entries: [_entry('entry-1', loggedAt: '2026-07-13T06:05:00Z')],
        ),
      );

      final ends = await storedEnds(harness);
      expect(ends, hasLength(1), reason: 'S-16004 a phone end is the end');
      expect(
        ends.single.payload,
        {
          'entryId': 'end-s-w1',
          'eventId': 'end-s-w1',
          'kind': WatchObservationKind.sessionEnd,
          'loggedAt': utcIso(endedAt),
          'startedAt': utcIso(startedAt),
          'endedAt': utcIso(endedAt),
          'status': WatchSessionStatus.completed,
          'followed': true,
        },
        reason:
            'S-16004 the session was created by the phone\'s snapshot, so the '
            'wrist followed it into the end (D-16003)',
      );
      final contents = await harness.store.readAll();
      expect(contents.sessions.last.recordId, 'snap-msg-snap-2');
      expect(
        ends.single.sequence,
        lessThan(contents.sessions.last.sequence),
        reason: 'S-16004 the end is stored before the snapshot\'s terminal row',
      );
    });

    test('S-16005 a phone lifecycle end captures its end with the payload\'s '
        'instant', () async {
      final harness = _Harness();
      final engine = await harness.runningEngine();
      await engine.applyMessage(
        _snapshotOf(
          's-w1',
          messageId: 'msg-snap-1',
          sentAt: '2026-07-13T06:10:00Z',
          entries: [_entry('entry-1', loggedAt: '2026-07-13T06:05:00Z')],
        ),
      );
      harness.clock.now = DateTime.utc(2026, 7, 13, 6, 20);

      await engine.applyMessage(
        _lifecycleOf(
          's-w1',
          messageId: 'msg-life-2',
          state: WatchLifecycleState.completed,
          sentAt: '2026-07-13T06:20:00Z',
          at: '2026-07-13T06:19:00Z',
        ),
      );

      final ends = await storedEnds(harness);
      expect(ends, hasLength(1), reason: 'S-16005 a lifecycle end is the end');
      expect(ends.single.payload, {
        'entryId': 'end-s-w1',
        'eventId': 'end-s-w1',
        'kind': WatchObservationKind.sessionEnd,
        'loggedAt': '2026-07-13T06:20:00.000Z',
        'startedAt': '2026-07-13T06:05:00.000Z',
        'endedAt': '2026-07-13T06:19:00.000Z',
        'status': WatchSessionStatus.completed,
        'followed': true,
      }, reason: 'S-16005 `endedAt` is the payload\'s `at`, not its delivery');
      final contents = await harness.store.readAll();
      expect(contents.sessions.last.recordId, 'life-msg-life-2');
      expect(
        ends.single.sequence,
        lessThan(contents.sessions.last.sequence),
        reason: 'S-16005 the end is stored before the lifecycle row',
      );
    });

    test('S-16006 a first-hearing already-finished snapshot captures '
        'nothing', () async {
      final harness = _Harness();
      final engine = await harness.runningEngine();

      await engine.applyMessage(
        _snapshotOf(
          'w-unknown',
          messageId: 'msg-snap-x',
          status: WatchSessionStatus.completed,
          sentAt: '2026-07-13T06:30:00Z',
          entries: [_entry('entry-x')],
        ),
      );

      expect(
        await storedEnds(harness),
        isEmpty,
        reason:
            'S-16006 the phone holds the whole session already — the wrist has '
            'no creation row to say when it ran (D-16002)',
      );
      expect(emittedEnds(harness), isEmpty);
      expect(engine.session!.sessionId, 'w-unknown');
      expect(
        engine.session!.status,
        WatchSessionStatus.completed,
        reason: 'S-16006 the terminal row is stored exactly as before',
      );
      expect(
        engine.entries.map((entry) => entry.entryId),
        ['entry-x'],
        reason: 'S-16006 and so is the entry it carries',
      );
    });

    test('S-16007 the end is still owed after another session started', () async {
      final harness = _Harness();
      final ids = ['w1', 'w2'];
      var next = 0;
      var records = 0;
      final engine = await harness.runningEngine(
        engine: WatchSessionEngine(
          harness.store,
          onEmit: harness.emitted.add,
          validator: _validator(),
          clock: harness.clock.call,
          idFactory: () => 'rec-${++records}',
          sessionIdFactory: () => ids[next++],
        ),
      );
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );
      await engine.appendObservation(
        _setEvent(harness.clock, entryId: 'entry-1'),
      );
      harness.clock.advance(const Duration(minutes: 10));
      await engine.finishSession();
      harness.clock.advance(const Duration(minutes: 5));
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );
      expect(
        engine.session!.sessionId,
        'w2',
        reason: 'the fixture moves the wrist on to a second session',
      );
      await engine.appendObservation(
        _setEvent(harness.clock, entryId: 'entry-2'),
      );

      final pending = [
        for (final envelope in engine.pendingObservations())
          ..._eventsOf(envelope).map(
            (event) => (sessionId: envelope['sessionId'], event: event),
          ),
      ];
      expect(
        pending.map((row) => row.event['entryId']),
        containsAll(<Object?>['entry-1', 'end-w1', 'entry-2']),
        reason:
            'S-16007 D-16005 the re-offer covers every session\'s unconfirmed '
            'rows, so the first session\'s end is not lost when the next starts',
      );
      expect(
        [
          for (final row in pending)
            if (row.event['entryId'] == 'end-w1') row.sessionId,
        ],
        ['w1'],
        reason: 'S-16007 and the end is re-offered under the session it ended',
      );
    });
  });

  group('S-14608 a set is never held twice', () {
    test('S-14608 one entryId is one row, whatever carried it', () async {
      final harness = _Harness();
      final ids = ['s-w1', 's-w2'];
      var next = 0;
      var records = 0;
      final engine = await harness.runningEngine(
        engine: WatchSessionEngine(
          harness.store,
          onEmit: harness.emitted.add,
          validator: _validator(),
          clock: harness.clock.call,
          idFactory: () => 'rec-${++records}',
          sessionIdFactory: () => ids[next++],
        ),
      );
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );
      await engine.appendObservation({
        'entryId': 'entry-1',
        'eventId': 'evt-wrist-1',
        'kind': WatchObservationKind.set,
        'loggedAt': '2026-07-13T06:00:00Z',
        'sessionExerciseId': 'sx-bench',
        'exerciseId': 'ex-sx-bench',
        'reps': 8,
        'loadKg': 80,
      });

      // The phone's snapshot re-carries the same entry twice, under two ids
      // the wrist has never held.
      for (final messageId in ['msg-dup-1', 'msg-dup-2']) {
        await engine.applyMessage(
          _snapshotOf(
            's-w1',
            messageId: messageId,
            entries: [_entry('entry-1')],
          ),
        );
      }

      expect(
        engine.entries.map((entry) => entry.entryId),
        ['entry-1'],
        reason: 'the entry id is the identity, not the event id it arrived on',
      );
      expect(
        engine.observations,
        hasLength(1),
        reason: 'one held set, one row',
      );

      // The same entry again, this time merged behind a terminal row.
      await engine.finishSession();
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-squat')],
      );
      await engine.applyMessage(
        _snapshotOf(
          's-w1',
          messageId: 'msg-dup-3',
          sentAt: '2026-07-13T06:40:00Z',
          entries: [
            _entry('entry-1'),
            _entry('entry-2', loggedAt: '2026-07-13T06:30:00Z'),
          ],
        ),
      );

      final storedRows = (await harness.store.readAll()).observations
          .where((row) => row.sessionId == 's-w1')
          .map((row) => row.payload['entryId'])
          .toList();
      expect(
        storedRows,
        ['entry-1', 'end-s-w1', 'entry-2'],
        reason: 'the late merge adds what is new and doubles nothing, and the '
            'end the finish captured sits between the two sets (S-16001)',
      );
    });
  });

  group('S-14611 late actions on a finished workout change no status', () {
    test('S-14611 a start, an active snapshot, a discard and a later end all '
        'leave the first ending standing', () async {
      final harness = _Harness(sessionId: 's-w1');
      final engine = await harness.runningEngine();
      await engine.createSession(
        modality: null,
        exercises: [_exercise('sx-bench')],
      );
      harness.clock.now = DateTime.utc(2026, 7, 13, 6, 10);
      await engine.finishSession();
      final endedAt = engine.session!.recordedAt;

      await engine.applyMessage(
        _lifecycleOf(
          's-w1',
          messageId: 'life-started-late',
          state: WatchLifecycleState.started,
          sentAt: '2026-07-13T06:20:00Z',
        ),
      );
      await engine.applyMessage(
        _snapshotOf(
          's-w1',
          messageId: 'snap-active-late',
          sentAt: '2026-07-13T06:30:00Z',
          entries: [_entry('entry-late', loggedAt: '2026-07-13T06:25:00Z')],
          timers: {'rest': _runningRest('2026-07-13T06:29:00Z')},
        ),
      );
      await engine.abandonSession();
      await engine.applyMessage(
        _lifecycleOf(
          's-w1',
          messageId: 'life-completed-late',
          state: WatchLifecycleState.completed,
          sentAt: '2026-07-13T06:50:00Z',
        ),
      );

      expect(engine.session!.status, WatchSessionStatus.completed);
      expect(
        engine.session!.recordedAt,
        endedAt,
        reason: 'no late frame moves the end (D-14604)',
      );
      expect(
        engine.entries.map((entry) => entry.entryId),
        ['end-s-w1', 'entry-late'],
        reason: 'the late set still merges (O-4), beside the end the first '
            'finish captured (S-16001)',
      );
      expect(
        engine.entries.where((entry) => entry.entryId == 'entry-late'),
        hasLength(1),
      );
      expect(
        engine.timerFor(WatchTimerKind.rest),
        isNull,
        reason: 'no timer runs on a finished session',
      );

      engine.replaySessionEnd();

      expect(harness.emitted.last['payload'], {
        'state': WatchSessionStatus.completed,
        'at': utcIso(endedAt),
      }, reason: 'the end the phone hears is the first one, not the last');
      expect(harness.emitted.last['sentAt'], utcIso(endedAt));
    });
  });
}

/// Names that may not appear on a synced entity: a record is appended and never
/// rewritten, so nothing may be *named* for a mutation. The verb list is
/// deliberately over-inclusive, and the optional leading `_` matters — a private
/// mutator is still a mutator.
final RegExp _mutatingName = RegExp(
  r'^_?(update|delete|remove|replace|edit|overwrite|write|clear|purge|wipe|'
  r'reset|drop|truncate|erase|forget|modify|mutate|destroy|set)',
  caseSensitive: false,
);

/// Method names declared at member level (two-space indent, no deeper nesting).
/// Constructors are skipped: a declaration is a method only when its name is
/// not capitalised.
Set<String> _declaredMethods(String source) =>
    RegExp(
          r'^ {2}(?!\s)(?:Future<[^>]*>|void|[\w<>,?\s]+)\s+(\w+)(?:<[^>]*>)?\s*\(',
          multiLine: true,
        )
        .allMatches(source)
        .map((match) => match.group(1)!)
        .where((name) => name[0].toLowerCase() == name[0])
        .toSet();

/// Strips `//` line comments and `/* … */` blocks so a doc comment cannot trip
/// a source guard — the same approach as
/// `test/navigation_contract_enforcement_test.dart`.
String _stripComments(String source) {
  final withoutBlocks = source.replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '');
  return withoutBlocks
      .split('\n')
      .map((line) {
        final index = line.indexOf('//');
        return index < 0 ? line : line.substring(0, index);
      })
      .join('\n');
}
