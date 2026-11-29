// The wrist's timing lines as the screens write them: the rest ping line the
// rest screen leaves before its tap, the countdown tap line the logging screen
// leaves before its haptic, and the shell handing its log to both (plan 321).
//
// Plan: `docs/plans/2026-11-24-321-wear-alert-timing-log-plan/
// 2026-11-24-321-wear-alert-timing-log-plan.md`
//   S-32104 one rest_ping per boundary, none between               → case 1
//   S-32104 a tick that lands after a gap reads its real lateness  → case 2
//   S-32104 interval Off writes nothing                            → case 3
//   S-32105 a countdown that ends writes one countdown_alert       → case 4
//   S-32105 the shell hands its log to the surfaces                → case 5
//
// `testWidgets` with explicit pumps only: the screens and the shell own a 1 s
// periodic ticker, so `pumpAndSettle` is never used and never a real
// `Future.delayed`. Each screen is disposed at the end of its test with a
// `SizedBox` pump so its ticker does not outlive the test. Helpers are copied
// from `test/watch_logging_surfaces_test.dart` and
// `test/wear_diagnostics_shell_test.dart`, not imported from them.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain_watch_link/omnitrain_watch_link.dart';

import 'package:omnitrain/core/services/diagnostics_log.dart';
import 'package:omnitrain/core/services/diagnostics_storage.dart';
import 'package:omnitrain/watch/app/wear_app.dart';
import 'package:omnitrain/watch/app/wear_watch_transport.dart';
import 'package:omnitrain/watch/logging/watch_logging_screen.dart';
import 'package:omnitrain/watch/logging/watch_logging_state.dart';
import 'package:omnitrain/watch/logging/watch_metric_stepping.dart';
import 'package:omnitrain/watch/logging/watch_rest_screen.dart';
import 'package:omnitrain/watch/logging/watch_timer_haptics.dart';
import 'package:omnitrain/watch/nutrition/watch_nutrition_state.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_records.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/start/watch_session_start_paths.dart';
import 'package:omnitrain/watch/start/watch_sync_orchestrator.dart';

const MethodChannel _methods = MethodChannel('omnitrain/watch_link/methods');
const EventChannel _events = EventChannel('omnitrain/watch_link/events');

TestDefaultBinaryMessenger get _messenger =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

/// Deterministic clock. Timestamps in an emitted line are asserted against
/// this, never against `DateTime.now()` — except in the shell case, where the
/// shell's own state reads the real clock and the fake zone's clock is what
/// `DateTime.now()` returns inside `testWidgets`.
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

/// Records what the surfaces asked the haptic channel to play, so the wiring
/// from a due countdown or a rest boundary to the channel can be asserted
/// rather than assumed.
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

/// Counts the `rest_ping` lines the log already holds at the instant the ping
/// is played, so "the line is written before the tap" is asserted by order
/// rather than assumed.
class _OrderHaptics extends _RecordingHaptics {
  _OrderHaptics(this.log);

  final DiagnosticsLog log;
  final List<int> linesAtPing = [];

  @override
  void playRestPing() {
    linesAtPing.add(log.events().where((e) => e.kind == 'rest_ping').length);
    super.playRestPing();
  }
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

  group('S-32104 the rest screen lines', () {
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
      clock = _Clock(DateTime.utc(2026, 11, 24, 9));
      haptics = _RecordingHaptics();
      log = _log(clock);
    });

    testWidgets('S-32104 one rest_ping per boundary, none between', (
      tester,
    ) async {
      final surface = await surfaceFor(
        'resistance_lifting',
        _slot('sx-bench', ['reps', 'sets', 'load']),
        restPingSeconds: 30,
      );

      await surface.log();
      clock.advance(const Duration(seconds: 29));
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

      Future<void> tick() async {
        clock.advance(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
      }

      // Elapsed 30: the first boundary, caught on the tick that lands on it.
      await tick();
      await tick();

      final pings = _ofKind(log, 'rest_ping');
      expect(pings, hasLength(1));
      expect(pings.single.detail, 'boundary=30s elapsed=30s late=0s');
      expect(pings.single.session, engine.session!.sessionId);
      expect(haptics.restPings, 1);

      // Elapsed 31..59: no boundary, nothing new.
      for (var elapsed = 32; elapsed <= 59; elapsed++) {
        await tick();
      }
      expect(_ofKind(log, 'rest_ping'), hasLength(1));

      // Elapsed 60: the second boundary; 61 adds nothing.
      await tick();
      await tick();
      final pings2 = _ofKind(log, 'rest_ping');
      expect(pings2, hasLength(2));
      expect(pings2[1].detail, 'boundary=60s elapsed=60s late=0s');
      expect(haptics.restPings, 2);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
      'S-32104 a tick that lands after a gap reads its real lateness',
      (tester) async {
        final surface = await surfaceFor(
          'resistance_lifting',
          _slot('sx-bench', ['reps', 'sets', 'load']),
          restPingSeconds: 30,
        );

        await surface.log();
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

        // One step over the boundary: the screen catches up once, not once per
        // skipped multiple of the interval.
        clock.advance(const Duration(seconds: 37));
        await tester.pump(const Duration(seconds: 1));

        final pings = _ofKind(log, 'rest_ping');
        expect(pings, hasLength(1));
        expect(pings.single.detail, 'boundary=30s elapsed=37s late=7s');

        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets('S-32104 the line is written before the tap is played', (
      tester,
    ) async {
      final ordered = _OrderHaptics(log);
      final surface = await surfaceFor(
        'resistance_lifting',
        _slot('sx-bench', ['reps', 'sets', 'load']),
        restPingSeconds: 30,
      );

      await surface.log();
      await tester.pumpWidget(
        MaterialApp(
          home: WatchRestScreen(
            state: surface,
            haptics: ordered,
            onNext: () {},
          ),
        ),
      );
      await tester.pump();

      for (var i = 0; i < 61; i++) {
        clock.advance(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
      }

      expect(ordered.restPings, 2);
      expect(
        ordered.linesAtPing,
        [1, 2],
        reason: 'each ping finds its own line already written',
      );

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('S-32104 interval Off writes nothing', (tester) async {
      final surface = await surfaceFor(
        'resistance_lifting',
        _slot('sx-bench', ['reps', 'sets', 'load']),
        restPingSeconds: 0,
      );

      await surface.log();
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

      for (var i = 0; i < 90; i++) {
        clock.advance(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
      }

      expect(_ofKind(log, 'rest_ping'), isEmpty);
      expect(haptics.restPings, 0);

      await tester.pumpWidget(const SizedBox());
    });
  });

  group('S-32105 the countdown line and the shell', () {
    late _Clock clock;
    late _RecordingHaptics haptics;
    late DiagnosticsLog log;

    setUp(() {
      clock = _Clock(DateTime.utc(2026, 11, 24, 9));
      haptics = _RecordingHaptics();
      log = _log(clock);
    });

    testWidgets('S-32105 a countdown that ends writes one countdown_alert', (
      tester,
    ) async {
      final engine = WatchSessionEngine(
        InMemoryWatchSessionStore(),
        clock: clock.call,
      );
      await engine.createSession(
        modality: 'sports',
        exercises: [
          _slot('sx-round', ['time', 'rounds']),
        ],
      );
      final surface = WatchLoggingState(
        engine: engine,
        clock: clock.call,
        diagnostics: log,
      );
      final length = surface.fields
          .firstWhere(
            (field) => field.metricKey == WatchMetricKey.roundDuration,
          )
          .value;
      final startedAt = clock.now;

      // The period starts from the state's own Start (plan 330): the screen
      // opens on a countdown that is already running.
      await surface.startWork();

      await tester.pumpWidget(
        MaterialApp(
          home: WatchLoggingScreen(state: surface, haptics: haptics),
        ),
      );
      await tester.pump();

      // The round countdown ran while the screen did not. Coming back is the
      // moment its tap is owed.
      clock.advance(const Duration(minutes: 5));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();

      final lateMs = clock.now
          .difference(startedAt.add(Duration(seconds: length.toInt())))
          .inMilliseconds;
      final alerts = _ofKind(log, 'countdown_alert');
      expect(alerts, hasLength(1));
      expect(alerts.single.session, engine.session!.sessionId);
      expect(alerts.single.detail, 'timer=round late=${lateMs}ms');
      expect(haptics.played, hasLength(1));

      // One line per milestone, not one per tick: the screen is up while the
      // (now drained) countdown would be long over.
      for (var i = 0; i < 4; i++) {
        clock.advance(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
      }
      final alertsAfter = _ofKind(log, 'countdown_alert');
      expect(alertsAfter, hasLength(1));
      expect(alertsAfter.single.detail, alerts.single.detail);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('S-32105 the shell hands its log to the surfaces', (
      tester,
    ) async {
      DateTime? restBase;
      final harness = _ShellHarness(
        log: log,
        units: const WatchUnitPreferences(restPingSeconds: 30),
        engineClock: () => restBase ?? DateTime.now().toUtc(),
      );

      await harness.runningSession();
      await _open(tester, harness);

      // The shell's own state reads the real clock while the engine takes an
      // injected one, so the rest is started in the past: the ping is owed the
      // moment the shell shows the surface.
      restBase = DateTime.now().toUtc().subtract(const Duration(seconds: 31));
      await harness.engine.startTimer(WatchTimerKind.rest);
      restBase = null;

      // The shell rebuilds on its own once-a-second ticker: the first 1 s
      // pump shows the rest surface, the next one drives its ping.
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(WatchRestScreen), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));

      final pings = _ofKind(log, 'rest_ping');
      expect(pings, isNotEmpty);
      final pattern = RegExp(r'^boundary=30s elapsed=3[12]s late=[12]s$');
      for (final ping in pings) {
        expect(
          pattern.hasMatch(ping.detail ?? ''),
          isTrue,
          reason: 'actual detail was ${ping.detail}',
        );
      }
      expect(
        pings.every((ping) => (ping.detail ?? '').startsWith('boundary=30s')),
        isTrue,
      );

      await tester.pumpWidget(const SizedBox());
      // The cue's later taps are timers (plan 337): let the pattern play out.
      await tester.pump(const Duration(seconds: 1));
    });
  });
}

class _ShellHarness {
  _ShellHarness({
    this.log,
    this.units = const WatchUnitPreferences(),
    DateTime Function()? engineClock,
  }) : store = InMemoryWatchSessionStore(),
       transport = WearWatchTransport(link: WatchLink(), diagnostics: log) {
    engine = WatchSessionEngine(
      store,
      clock: engineClock,
      onEmit: transport.send,
    );
    paths = WatchSessionStartPaths(engine: engine, store: store);
    nutrition = WatchNutritionState(engine: engine, store: store);
    orchestrator = WatchSyncOrchestrator(
      transport: transport,
      paths: paths,
      engine: engine,
      nutrition: nutrition,
    );
  }

  final DiagnosticsLog? log;
  final WatchUnitPreferences units;
  final InMemoryWatchSessionStore store;
  final WearWatchTransport transport;
  late final WatchSessionEngine engine;
  late final WatchSessionStartPaths paths;
  late final WatchNutritionState nutrition;
  late final WatchSyncOrchestrator orchestrator;

  Widget app() => WearApp(
    engine: engine,
    paths: paths,
    nutrition: nutrition,
    orchestrator: orchestrator,
    transport: transport,
    units: units,
    diagnostics: log,
  );

  Future<void> runningSession() => engine.createSession(
    modality: 'resistance_lifting',
    exercises: [
      {
        'sessionExerciseId': 'sx-a',
        'exerciseId': 'ex-a',
        'name': 'Squat',
        'capabilities': ['reps', 'sets', 'load'],
      },
    ],
  );
}

Future<void> _open(WidgetTester tester, _ShellHarness harness) async {
  await tester.pumpWidget(harness.app());
  for (var i = 0; i < 8; i++) {
    await tester.pump();
  }
}
