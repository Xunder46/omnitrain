// The Wear rest screen stops pinging once a rest has run 30 minutes: the last
// ping is the last boundary before the cap, and a tick at or past the cap
// plays nothing and writes nothing (plan 336, D-33607).
//
// Plan: `docs/plans/2026-11-27-336-wear-rest-wrist-down-plan/
// 2026-11-27-336-wear-rest-wrist-down-plan.md` S-33612.
//
// The harness is copied from `test/wear_alert_timing_log_screen_test.dart`
// (the group `S-32104 the rest screen lines`), not imported from it:
// `testWidgets` with explicit pumps only — the screen owns a 1 s periodic
// ticker, so `pumpAndSettle` is never used and never a real `Future.delayed`.
// Each screen is disposed at the end of its test with a `SizedBox` pump so
// its ticker does not outlive the test.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omnitrain/core/services/diagnostics_log.dart';
import 'package:omnitrain/core/services/diagnostics_storage.dart';
import 'package:omnitrain/watch/logging/watch_logging_screen.dart';
import 'package:omnitrain/watch/logging/watch_logging_state.dart';
import 'package:omnitrain/watch/logging/watch_metric_stepping.dart';
import 'package:omnitrain/watch/logging/watch_rest_ping.dart';
import 'package:omnitrain/watch/logging/watch_rest_screen.dart';
import 'package:omnitrain/watch/logging/watch_timer_haptics.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';

const MethodChannel _methods = MethodChannel('omnitrain/watch_link/methods');
const EventChannel _events = EventChannel('omnitrain/watch_link/events');

TestDefaultBinaryMessenger get _messenger =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

/// Deterministic clock. Timestamps in an emitted line are asserted against
/// this, never against `DateTime.now()`.
class _Clock {
  _Clock(this.now);

  DateTime now;

  DateTime call() => now;

  void advance(Duration delta) => now = now.add(delta);
}

Map<String, Object?> _slot(String id, List<String> capabilities) => {
  'sessionExerciseId': id,
  'exerciseId': 'ex-$id',
  'name': id,
  'capabilities': capabilities,
};

DiagnosticsLog _log(_Clock clock) =>
    DiagnosticsLog(storage: InMemoryDiagnosticsStorage(), clock: clock.call);

/// Records what the surface asked the haptic channel to play, so the wiring
/// from a rest boundary to the channel can be asserted rather than assumed.
class _RecordingHaptics implements WatchHaptics {
  final List<WatchTimerMilestone> played = [];

  /// How many times the rest surface asked for its own ping.
  int restPings = 0;

  @override
  void play(WatchTimerMilestone milestone) {
    played.add(milestone);
  }

  @override
  void playRestPing() {
    restPings++;
  }

  @override
  void playPersonalRecord() {}

  int logged = 0;
  int nexts = 0;
  int finishes = 0;

  @override
  void playLogged() => logged++;

  @override
  void playNext() => nexts++;

  @override
  void playFinished() => finishes++;

  @override
  void playDetent() {}
}

List<DiagnosticsEvent> _ofKind(DiagnosticsLog log, String kind) => [
  for (final event in log.events())
    if (event.kind == kind) event,
];

void main() {
  setUp(() {
    _messenger.setMockMethodCallHandler(_methods, (call) async {
      return switch (call.method) {
        'status' => <String, Object?>{
          'supported': true,
          'paired': true,
          'appInstalled': true,
          'activated': true,
          'reachable': false,
        },
        _ => null,
      };
    });
    _messenger.setMockStreamHandler(
      _events,
      MockStreamHandler.inline(
        onListen: (arguments, events) {},
        onCancel: (arguments) {},
      ),
    );
  });

  tearDown(() {
    _messenger.setMockMethodCallHandler(_methods, null);
    _messenger.setMockStreamHandler(_events, null);
  });

  group('S-33612 the 30-minute limit', () {
    late _Clock clock;
    late WatchSessionEngine engine;
    late _RecordingHaptics haptics;
    late DiagnosticsLog log;

    Future<WatchLoggingState> surfaceFor(
      String modality,
      Map<String, Object?> slot, {
      required int restPingSeconds,
    }) async {
      engine = WatchSessionEngine(
        InMemoryWatchSessionStore(),
        clock: clock.call,
      );
      await engine.createSession(modality: modality, exercises: [slot]);
      return WatchLoggingState(
        engine: engine,
        clock: clock.call,
        units: WatchUnitPreferences(restPingSeconds: restPingSeconds),
        diagnostics: log,
      );
    }

    setUp(() {
      clock = _Clock(DateTime.utc(2026, 11, 27, 9));
      haptics = _RecordingHaptics();
      log = _log(clock);
    });

    /// Ticks one second at a time until the rest reads [elapsed], so the
    /// screen's ticker is asked once per second, never several at once.
    Future<void> tickTo(
      WidgetTester tester,
      WatchLoggingState surface,
      int elapsed,
    ) async {
      while (surface.restElapsedSeconds()! < elapsed) {
        clock.advance(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
      }
    }

    testWidgets('S-33612: interval 30 pings the last boundary under 30 '
        'minutes', (tester) async {
      final surface = await surfaceFor(
        'resistance_lifting',
        _slot('sx-bench', ['reps', 'sets', 'load']),
        restPingSeconds: 30,
      );

      await surface.log();
      // The rest ran while the screen was off: the first tick is the first
      // look, one second under the cap.
      clock.advance(const Duration(seconds: 1798));
      await tester.pumpWidget(
        MaterialApp(
          home: WatchRestScreen(
            state: surface,
            haptics: haptics,
            onNext: () {},
          ),
        ),
      );
      await tester.pump();

      await tickTo(tester, surface, 1799);

      final pings = _ofKind(log, 'rest_ping');
      expect(pings, hasLength(1));
      expect(pings.single.detail, startsWith('boundary=1770s'));
      expect(haptics.restPings, 1);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('S-33612: interval 60 does not ping the 1800 s boundary', (
      tester,
    ) async {
      final surface = await surfaceFor(
        'resistance_lifting',
        _slot('sx-bench', ['reps', 'sets', 'load']),
        restPingSeconds: 60,
      );

      await surface.log();
      clock.advance(const Duration(seconds: 1798));
      await tester.pumpWidget(
        MaterialApp(
          home: WatchRestScreen(
            state: surface,
            haptics: haptics,
            onNext: () {},
          ),
        ),
      );
      await tester.pump();

      await tickTo(tester, surface, 1799);
      final pings = _ofKind(log, 'rest_ping');
      expect(pings, hasLength(1));
      expect(pings.single.detail, startsWith('boundary=1740s'));
      expect(haptics.restPings, 1);

      // Across the cap: the boundary at 1800 is reached and dropped.
      await tickTo(tester, surface, 1801);
      expect(_ofKind(log, 'rest_ping'), hasLength(1));
      expect(haptics.restPings, 1);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('S-33612: a rest already past 30 minutes pings nothing', (
      tester,
    ) async {
      final surface = await surfaceFor(
        'resistance_lifting',
        _slot('sx-bench', ['reps', 'sets', 'load']),
        restPingSeconds: 30,
      );

      await surface.log();
      clock.advance(const Duration(seconds: 7200));
      await tester.pumpWidget(
        MaterialApp(
          home: WatchRestScreen(
            state: surface,
            haptics: haptics,
            onNext: () {},
          ),
        ),
      );
      await tester.pump();

      for (var i = 0; i < 3; i++) {
        clock.advance(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
      }

      expect(haptics.restPings, 0);
      expect(_ofKind(log, 'rest_ping'), isEmpty);

      await tester.pumpWidget(const SizedBox());
    });

    test('S-33612: the cap is 1800 s', () {
      expect(WatchRestPing.maxPingSeconds, 1800);
    });
  });
}
