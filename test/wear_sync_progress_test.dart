// The sync window: the Dart port of the Apple `WatchSyncProgress` (plan 322,
// D-32205) and the orchestrator's hook-ups (S-32203, S-32204).
//
// S-32203 ports every case of the Swift suite
// `watch/watchos/Tests/WatchSessionEngineTests/WatchSyncProgressTests.swift`
// (S-8501..S-8507, S-8510, S-87b-12); the window is driven by an injected
// clock, so every boundary is asserted exactly rather than waited for.
// S-32204 drives a real `WatchSyncOrchestrator` with the same clock and the
// fixtures of `test/watch_snapshot_focus_wrist_test.dart` and
// `test/wear_modality_start_screen_test.dart`.
//
// Plain `test()`: no `testWidgets`, no Hive, no real clock.

import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_records.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/start/watch_session_start_paths.dart';
import 'package:omnitrain/watch/start/watch_sync_orchestrator.dart';
import 'package:omnitrain/watch/start/watch_sync_progress.dart';

import 'helpers/sync_protocol_harness.dart' show isoUtc, loadProtocolValidator;

/// The wrist's clock, moved by hand so a boundary is asserted exactly.
class _Clock {
  _Clock(this.now);

  DateTime now;

  DateTime call() => now;

  void advance(Duration delta) => now = now.add(delta);
}

/// A base unlike any other harness's, so a test that reads a stamp is reading
/// this file's stamps.
final DateTime _base = DateTime.utc(2026, 9, 2, 9, 17, 33);

/// The quiet and cap edges the copy pins, spelled locally for the arithmetic.
const Duration _quiet = Duration(seconds: 2);
const Duration _cap = Duration(seconds: 20);

_Clock _clock() => _Clock(_base);

Map<String, Object?> _exercise(String exerciseId, String name) =>
    <String, Object?>{
      'exerciseId': exerciseId,
      'name': name,
      'capabilities': <String>['sets', 'reps', 'load'],
    };

Map<String, Object?> _effort(String effortId) => <String, Object?>{
  'effortId': effortId,
  'exerciseId': 'r2',
  'exerciseName': 'Runner Two',
  'effortKind': 'set',
  'capabilities': <String>['sets', 'reps', 'load'],
  'targets': <String, Object?>{'sets': 3, 'reps': 5},
};

/// One `routines_down` envelope, the shape
/// `test/wear_modality_start_screen_test.dart` carries.
Map<String, Object?> _routinesDown() => <String, Object?>{
  'protocolVersion': 1,
  'messageId': 'msg-routines-322b',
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
            'efforts': <Object?>[_effort('eff-r2')],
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

const String _phoneSessionId = 's-phone-322b';
const String _slotId = 'sx-focus-322b';

Map<String, Object?> _slot() => {
  'sessionExerciseId': _slotId,
  'exerciseId': 'ex-focus-322b',
  'name': 'Focus Bench 322b',
  'capabilities': ['reps', 'sets', 'load'],
};

/// One `session_snapshot` naming a modality the wrist has no row for: the
/// fixture that provokes `WatchEmissionRejected` out of a validating engine
/// (the shape `test/watch_snapshot_focus_wrist_test.dart` uses for S-12597c).
Map<String, Object?> _rejectedSnapshot(String messageId, DateTime sentAt) => {
  'protocolVersion': 1,
  'messageId': messageId,
  'sessionId': _phoneSessionId,
  'type': 'session_snapshot',
  'origin': 'phone',
  'sentAt': isoUtc(sentAt),
  'payload': <String, Object?>{
    'sessionId': _phoneSessionId,
    'revision': 7,
    'status': WatchSessionStatus.active,
    'currentExerciseIndex': 0,
    'exercises': [_slot()],
    'entries': const <Object?>[],
    'timers': const <String, Object?>{},
    'modality': 7,
  },
};

/// A transport that records what it was asked for and never invents a reply.
class _Transport implements WatchSyncTransport {
  @override
  bool isPhoneReachable = false;

  final List<DateTime?> requested = [];

  @override
  Future<void> requestRoutines({DateTime? since}) async {
    requested.add(since);
  }

  @override
  Future<void> requestSnapshot() async {}

  @override
  Future<void> send(Map<String, Object?> envelope) async {}
}

void main() {
  group('S-32203 the ported arithmetic (WatchSyncProgressTests.swift)', () {
    test(
      'S-32203 nothing is running until a sync begins, then it is (S-8501)',
      () {
        final clock = _clock();
        final progress = WatchSyncProgress(clock: clock.call);

        expect(progress.isActive(), isFalse);

        progress.begin();
        expect(progress.isActive(), isTrue);

        clock.advance(const Duration(milliseconds: 500));
        expect(progress.isActive(), isTrue);
      },
    );

    test('S-32203 a routines reply alone ends the sync two seconds later '
        '(S-8502)', () {
      final clock = _clock();
      final progress = WatchSyncProgress(clock: clock.call);
      progress.begin();

      clock.advance(const Duration(seconds: 1));
      progress.noteArrival('routines_down', at: clock.call());

      clock.advance(const Duration(milliseconds: 1900));
      expect(
        progress.isActive(),
        isTrue,
        reason: 'a tenth before the quiet window closes',
      );

      clock.advance(const Duration(milliseconds: 100));
      expect(
        progress.isActive(),
        isFalse,
        reason:
            'inactive at exactly two seconds after the arrival — not '
            'two after the begin',
      );
    });

    test('S-32203 each later batch restarts the quiet window (S-8503)', () {
      final clock = _clock();
      final progress = WatchSyncProgress(clock: clock.call);
      progress.begin();

      clock.advance(const Duration(seconds: 1));
      progress.noteArrival('routines_down', at: clock.call());

      clock.advance(const Duration(milliseconds: 1500));
      progress.noteArrival('exercises_down', at: clock.call());
      clock.advance(const Duration(milliseconds: 500));
      expect(
        progress.isActive(),
        isTrue,
        reason:
            'three seconds in, still running — the first reply did not '
            'end it',
      );

      clock.advance(const Duration(seconds: 1));
      progress.noteArrival('exercises_down', at: clock.call());

      clock.advance(const Duration(milliseconds: 1900));
      expect(
        progress.isActive(),
        isTrue,
        reason: 'a tenth before the newest batch goes quiet',
      );

      clock.advance(const Duration(milliseconds: 100));
      expect(
        progress.isActive(),
        isFalse,
        reason: 'inactive two seconds after the newest batch',
      );
    });

    test('S-32203 a sync with no reply at all ends at the cap (S-8504)', () {
      final clock = _clock();
      final progress = WatchSyncProgress(clock: clock.call);
      progress.begin();

      clock.advance(_cap - const Duration(milliseconds: 100));
      expect(
        progress.isActive(),
        isTrue,
        reason: 'still running just before the cap',
      );

      clock.advance(const Duration(milliseconds: 100));
      expect(
        progress.isActive(),
        isFalse,
        reason: 'inactive at the cap exactly',
      );

      expect(
        WatchSyncProgressCopy.cap,
        _cap,
        reason: 'the cap is twenty seconds',
      );
      expect(WatchSyncProgressCopy.quiet, _quiet);
    });

    test('S-32203 a foods reply alone cannot satisfy the routines gate '
        '(S-8505)', () {
      final clock = _clock();
      final progress = WatchSyncProgress(clock: clock.call);
      progress.begin();

      clock.advance(const Duration(seconds: 1));
      progress.noteArrival('foods_down', at: clock.call());

      clock.advance(_quiet);
      expect(
        progress.isActive(),
        isTrue,
        reason:
            'two seconds after a foods reply alone: still waiting for '
            'the routines',
      );

      clock.advance(const Duration(seconds: 16, milliseconds: 900));
      expect(
        progress.isActive(),
        isTrue,
        reason: 'still running just before the cap',
      );

      clock.advance(const Duration(milliseconds: 100));
      expect(
        progress.isActive(),
        isFalse,
        reason: 'the cap ends it with the routines missing',
      );
    });

    test('S-32203 a begin while running continues the window; a fresh one '
        'forgets (S-8506)', () {
      final clock = _clock();
      final progress = WatchSyncProgress(clock: clock.call);
      progress.begin();

      clock.advance(const Duration(seconds: 1));
      progress.noteArrival('routines_down', at: clock.call());

      clock.advance(const Duration(milliseconds: 500));
      progress.begin();
      clock.advance(const Duration(milliseconds: 1500));
      expect(
        progress.isActive(),
        isFalse,
        reason:
            'begin while running did not restart the window (it would '
            'run until 3.5)',
      );

      progress.begin();
      expect(
        progress.isActive(),
        isTrue,
        reason: 'a begin after it ended starts a fresh sync',
      );

      clock.advance(const Duration(seconds: 1));
      progress.noteArrival('exercises_down', at: clock.call());

      clock.advance(const Duration(seconds: 3));
      expect(
        progress.isActive(),
        isTrue,
        reason: 'the earlier routines reply does not finish the fresh sync',
      );

      clock.advance(const Duration(seconds: 9));
      expect(
        progress.isActive(),
        isTrue,
        reason:
            'a reply alone does not finish it: the fresh sync still '
            'waits for the routines',
      );

      clock.advance(const Duration(seconds: 7));
      expect(
        progress.isActive(),
        isFalse,
        reason: 'the fresh sync ends at its own cap',
      );
    });

    test('S-32203 a non-reply message neither ends nor extends the sync '
        '(S-8507)', () {
      final clock = _clock();
      final progress = WatchSyncProgress(clock: clock.call);
      progress.begin();

      clock.advance(const Duration(milliseconds: 500));
      progress.noteArrival('timer_state', at: clock.call());
      clock.advance(const Duration(milliseconds: 500));
      expect(
        progress.isActive(),
        isTrue,
        reason: 'a timer state alone does not end it',
      );

      progress.noteArrival('routines_down', at: clock.call());

      clock.advance(const Duration(milliseconds: 1500));
      progress.noteArrival('timer_state', at: clock.call());
      clock.advance(const Duration(milliseconds: 400));
      progress.noteArrival('receipt', at: clock.call());

      clock.advance(const Duration(milliseconds: 100));
      expect(
        progress.isActive(),
        isFalse,
        reason:
            'the quiet window runs from the routines reply at 1.0, not '
            'the later timer state',
      );
    });

    test('S-32203 replies arriving in any order end the sync at the newest '
        '(S-8510)', () {
      final clock = _clock();
      final progress = WatchSyncProgress(clock: clock.call);
      progress.begin();

      clock.advance(const Duration(seconds: 1));
      progress.noteArrival('exercises_down', at: clock.call());

      clock.advance(_quiet);
      progress.noteArrival('routines_down', at: clock.call());

      clock.advance(const Duration(milliseconds: 1900));
      expect(
        progress.isActive(),
        isTrue,
        reason: 'a tenth before the newest reply goes quiet',
      );

      clock.advance(const Duration(milliseconds: 100));
      expect(
        progress.isActive(),
        isFalse,
        reason:
            'inactive two seconds after the routines reply, which came '
            'second',
      );
    });

    test('S-32203 the bests reply keeps the sync running until its own quiet '
        'window (S-87b-12)', () {
      final clock = _clock();
      final progress = WatchSyncProgress(clock: clock.call);
      progress.begin();

      final began = clock.now;
      progress.noteArrival(
        'routines_down',
        at: began.add(const Duration(seconds: 1)),
      );
      progress.noteArrival(
        'bests_down',
        at: began.add(const Duration(milliseconds: 1500)),
      );

      expect(
        progress.isActive(at: began.add(const Duration(milliseconds: 3400))),
        isTrue,
        reason: 'a tenth before the bests reply goes quiet: still syncing',
      );
      expect(
        progress.isActive(at: began.add(const Duration(milliseconds: 3500))),
        isFalse,
        reason:
            'finished two seconds after the bests frame, not two after '
            'the routines',
      );
    });

    test('S-32203 a straggling bests reply does not revive the sync '
        '(S-87b-12)', () {
      final clock = _clock();
      final progress = WatchSyncProgress(clock: clock.call);
      progress.begin();

      final began = clock.now;
      progress.noteArrival(
        'routines_down',
        at: began.add(const Duration(seconds: 1)),
      );

      expect(
        progress.isActive(at: began.add(_quiet + const Duration(seconds: 1))),
        isFalse,
        reason: 'the routines-only window has already closed',
      );

      progress.noteArrival(
        'bests_down',
        at: began.add(_quiet + const Duration(seconds: 1)),
      );

      expect(
        progress.isActive(at: began.add(_quiet + const Duration(seconds: 1))),
        isFalse,
        reason: 'a bests frame after the sync ended leaves it ended',
      );
    });

    test('S-32203 endedWithoutAnswer: true only after the cap with no '
        'routines', () {
      final clock = _clock();
      final neverBegan = WatchSyncProgress(clock: clock.call);
      expect(neverBegan.endedWithoutAnswer(), isFalse);

      final progress = WatchSyncProgress(clock: clock.call);
      progress.begin();

      clock.advance(_cap - const Duration(milliseconds: 100));
      expect(
        progress.endedWithoutAnswer(),
        isFalse,
        reason: 'before the cap a running sync is not an unanswered one',
      );

      clock.advance(const Duration(milliseconds: 100));
      expect(
        progress.endedWithoutAnswer(),
        isTrue,
        reason: 'the cap with no routines_down is the phone never answering',
      );

      final answered = WatchSyncProgress(clock: clock.call);
      answered.begin();
      clock.advance(const Duration(seconds: 1));
      answered.noteArrival('routines_down', at: clock.call());
      clock.advance(_cap);
      expect(
        answered.endedWithoutAnswer(),
        isFalse,
        reason: 'a sync that got its routines is never the no-answer case',
      );
    });
  });

  group('S-32204 the orchestrator feeds the window', () {
    late _Clock clock;
    late _Transport transport;
    late WatchSessionEngine engine;
    late WatchSessionStartPaths paths;
    late WatchSyncOrchestrator orchestrator;
    late WatchSyncProgress progress;

    setUp(() async {
      clock = _clock();
      transport = _Transport();
      engine = WatchSessionEngine(
        InMemoryWatchSessionStore(),
        validator: loadProtocolValidator(),
        clock: clock.call,
      );
      await engine.restore();
      paths = WatchSessionStartPaths(
        engine: engine,
        store: InMemoryWatchSessionStore(),
        clock: clock.call,
      );
      progress = WatchSyncProgress(clock: clock.call);
      orchestrator = WatchSyncOrchestrator(
        transport: transport,
        paths: paths,
        engine: engine,
        progress: progress,
      );
    });

    test(
      'S-32204 sync leaves the window active right after it returns',
      () async {
        await orchestrator.sync();
        expect(progress.isActive(), isTrue);
        expect(transport.requested, hasLength(1));
      },
    );

    test('S-32204 a routines_down arrival is noted, and two quiet seconds '
        'later the sync is over with an answer', () async {
      await orchestrator.sync();
      expect(await orchestrator.receive(_routinesDown()), isTrue);

      clock.advance(_quiet);
      expect(progress.isActive(), isFalse);
      expect(progress.endedWithoutAnswer(), isFalse);
    });

    test(
      'S-32204 a frame whose handler throws still notes its arrival',
      () async {
        await orchestrator.sync();
        clock.advance(const Duration(seconds: 1));
        expect(await orchestrator.receive(_routinesDown()), isTrue);

        clock.advance(const Duration(milliseconds: 1500));
        await expectLater(
          orchestrator.receive(_rejectedSnapshot('m-322b', clock.now)),
          throwsA(isA<WatchEmissionRejected>()),
        );

        // The snapshot's own arrival is the newest reply: quiet runs from it,
        // not from the routines frame (without the note it would be 3 s quiet
        // and the window closed).
        clock.advance(const Duration(milliseconds: 1500));
        expect(progress.isActive(), isTrue);
        expect(progress.endedWithoutAnswer(), isFalse);
      },
    );

    test(
      'S-32204 catchUp begins the window only when the phone is reachable',
      () async {
        await orchestrator.catchUp(reachable: false);
        expect(progress.isActive(), isFalse);

        await orchestrator.catchUp(reachable: true);
        expect(progress.isActive(), isTrue);
      },
    );
  });
}
