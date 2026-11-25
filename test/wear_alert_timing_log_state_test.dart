// The wrist's own timing notes: the rest ping line and the countdown tap line
// it writes into its diagnostics log (plan 321, D-32101..D-32103).
//
// Plan: `docs/plans/2026-11-24-321-wear-alert-timing-log-plan/
// 2026-11-24-321-wear-alert-timing-log-plan.md`
//   S-32101 a state with the log writes one `rest_ping` line per ping
//   S-32102 a state without a log, and a log whose storage throws, never throw
//   S-32103 `countdown_alert` lines carry the kind and a never-negative lateness
//
// Plain `test()` throughout; the fixture clock is moved by hand (no real-clock
// thresholds, never a real `Future.delayed`). The harness is copied from
// `test/wear_bodyweight_load_test.dart`, not imported from it.

import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/services/diagnostics_log.dart';
import 'package:omnitrain/core/services/diagnostics_storage.dart';
import 'package:omnitrain/watch/logging/watch_logging_state.dart';
import 'package:omnitrain/watch/logging/watch_timer_haptics.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_records.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';

/// Deterministic clock. The engine, the surface and the log all read time only
/// through an injected clock, so nothing here waits on `DateTime.now()`.
class _Clock {
  _Clock(this.now);

  DateTime now;

  DateTime call() => now;

  void advance(Duration delta) => now = now.add(delta);
}

Map<String, Object?> _slot(String id, String name, List<String> capabilities) =>
    {
      'sessionExerciseId': id,
      'exerciseId': 'ex-$id',
      'name': name,
      'capabilities': capabilities,
    };

/// A storage whose append throws, for the log's own never-throw guarantee
/// (S-32102).
class _ThrowingStorage implements DiagnosticsStorage {
  @override
  String read() => '';

  @override
  bool append(String text) => throw StateError('append failed');

  @override
  bool replace(String text) => false;
}

void main() {
  late _Clock clock;
  late WatchSessionEngine engine;

  Future<WatchLoggingState> stateFor({DiagnosticsLog? diagnostics}) async {
    engine = WatchSessionEngine(InMemoryWatchSessionStore(), clock: clock.call);
    await engine.createSession(
      modality: 'resistance_lifting',
      exercises: [
        _slot('sx-a', 'Alpha Press', ['reps', 'sets', 'load']),
      ],
    );
    return WatchLoggingState(
      engine: engine,
      clock: clock.call,
      diagnostics: diagnostics,
    );
  }

  setUp(() {
    clock = _Clock(DateTime.utc(2026, 11, 24, 9));
  });

  group('S-32101 the rest ping line', () {
    test('S-32101 a ping 5 s past its 60 s boundary is noted once, with the '
        'session id and the exact detail', () async {
      final log = DiagnosticsLog(
        storage: InMemoryDiagnosticsStorage(),
        clock: clock.call,
      );
      final state = await stateFor(diagnostics: log);

      await engine.startTimer(WatchTimerKind.rest);
      clock.advance(const Duration(seconds: 65));
      expect(state.restElapsedSeconds(), 65);

      state.noteRestPing(boundarySeconds: 60);

      final events = log.events();
      expect(events, hasLength(1));
      expect(events.single.kind, 'rest_ping');
      expect(events.single.session, engine.session!.sessionId);
      expect(events.single.detail, 'boundary=60s elapsed=65s late=5s');
    });
  });

  group('S-32102 nothing the note can throw', () {
    test(
      'S-32102 a state built without a log returns from both notes',
      () async {
        final state = await stateFor();

        expect(() => state.noteRestPing(boundarySeconds: 60), returnsNormally);
        expect(
          () => state.noteCountdownAlert(
            WatchTimerMilestone(kind: WatchTimerKind.round, at: clock.now),
          ),
          returnsNormally,
        );
      },
    );

    test(
      'S-32102 a log whose storage throws on append leaves both notes normal',
      () async {
        final log = DiagnosticsLog(
          storage: _ThrowingStorage(),
          clock: clock.call,
        );
        final state = await stateFor(diagnostics: log);

        expect(() => state.noteRestPing(boundarySeconds: 60), returnsNormally);
        expect(
          () => state.noteCountdownAlert(
            WatchTimerMilestone(kind: WatchTimerKind.round, at: clock.now),
          ),
          returnsNormally,
        );
        expect(log.events(), isEmpty, reason: 'nothing reached the store');
      },
    );
  });

  group('S-32103 the countdown alert line', () {
    test(
      'S-32103 a tap 3 s after the completion instant reads late=3000ms',
      () async {
        final log = DiagnosticsLog(
          storage: InMemoryDiagnosticsStorage(),
          clock: clock.call,
        );
        final state = await stateFor(diagnostics: log);

        state.noteCountdownAlert(
          WatchTimerMilestone(
            kind: WatchTimerKind.round,
            at: clock.now.subtract(const Duration(seconds: 3)),
          ),
        );

        final events = log.events();
        expect(events, hasLength(1));
        expect(events.single.kind, 'countdown_alert');
        expect(events.single.session, engine.session!.sessionId);
        expect(events.single.detail, 'timer=round late=3000ms');
      },
    );

    test(
      'S-32103 a tap 400 ms after the completion instant reads late=400ms',
      () async {
        final log = DiagnosticsLog(
          storage: InMemoryDiagnosticsStorage(),
          clock: clock.call,
        );
        final state = await stateFor(diagnostics: log);

        state.noteCountdownAlert(
          WatchTimerMilestone(
            kind: WatchTimerKind.round,
            at: clock.now.subtract(const Duration(milliseconds: 400)),
          ),
        );

        final events = log.events();
        expect(events, hasLength(1));
        expect(events.single.detail, 'timer=round late=400ms');
      },
    );

    test('S-32103 a completion instant in the future (the clock moved back) '
        'reads late=0ms, never negative', () async {
      final log = DiagnosticsLog(
        storage: InMemoryDiagnosticsStorage(),
        clock: clock.call,
      );
      final state = await stateFor(diagnostics: log);

      state.noteCountdownAlert(
        WatchTimerMilestone(
          kind: WatchTimerKind.round,
          at: clock.now.add(const Duration(seconds: 5)),
        ),
      );

      final events = log.events();
      expect(events, hasLength(1));
      expect(events.single.detail, 'timer=round late=0ms');
    });
  });
}
