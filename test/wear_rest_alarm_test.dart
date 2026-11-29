// The wrist's native rest alarm, plan 336 (D-33601..D-33605): the plan the
// surface derives, the alarm that arms and disarms the native scheduler, the
// screen that stays silent while it holds the ping, the real channel client,
// the native fires that land in the timing log, and the shell that keeps it
// all in step.
//
//   S-33601 restAlarmPlan(): a running rest and every null case
//   S-33602 sync(): arm once, repeat silently, disarm, re-arm
//   S-33603 a new interval or a new rest re-arms once, draining fires first
//   S-33611 retries: 2 s apart, at most 5, never while a call is in flight
//   S-33607 the rest screen silent while armed, pinging once it is let go
//   S-33608 the real channel client over a mocked omnitrain/wear_rest
//   S-33609 native fires written into the timing log
//   S-33610 the shell arms, disarms and disposes through the fake channel
//
// Mock-first: an in-memory store, a fake channel and a fake clock; never a
// real-clock threshold and never a real `Future.delayed` inside `testWidgets`.
// Helpers are copied from `test/wear_alert_timing_log_screen_test.dart` and
// `test/wear_permissions_up_front_test.dart`, not imported from them.

import 'dart:async';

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
import 'package:omnitrain/watch/logging/watch_rest_alarm.dart';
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
const MethodChannel _restWire = MethodChannel('omnitrain/wear_rest');

TestDefaultBinaryMessenger get _messenger =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

/// Deterministic clock; never a real-clock threshold in an assertion.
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

/// Records what the surfaces asked the haptic channel to play, so a ping the
/// rest screen owes is counted rather than assumed.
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

/// The native half as the alarm sees it: every call recorded, answers scripted,
/// and what the next `fires` returns handed in by the test.
class _FakeChannel implements WatchRestAlarmChannel {
  final List<String> calls = []; // 'arm:<startedAtMs>:<seconds>', 'disarm', 'fires'
  final List<bool> answers = []; // arm answers in order; empty means true
  List<WatchNativePing> pending = []; // what the next fires() returns (then emptied)

  /// When set, the next arm waits on it (an ask still in flight).
  Completer<bool>? gate;

  @override
  Future<bool> arm({
    required int startedAtMs,
    required int intervalSeconds,
  }) async {
    calls.add('arm:$startedAtMs:$intervalSeconds');
    final held = gate;
    if (held != null) return held.future;
    return answers.isEmpty ? true : answers.removeAt(0);
  }

  @override
  Future<void> disarm() async => calls.add('disarm');

  @override
  Future<List<WatchNativePing>> fires() async {
    calls.add('fires');
    final out = pending;
    pending = [];
    return out;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    _messenger.setMockMethodCallHandler(_methods, (call) async {
      return switch (call.method) {
        'status' => <String, Object?>{
          'supported': true,
          'paired': true,
          'appInstalled': true,
          'activated': true,
          'reachable': true,
        },
        _ => null,
      };
    });
    _messenger.setMockStreamHandler(
      _events,
      MockStreamHandler.inline(onListen: (arguments, events) {}),
    );
  });

  tearDown(() {
    _messenger.setMockMethodCallHandler(_methods, null);
    _messenger.setMockStreamHandler(_events, null);
    _messenger.setMockMethodCallHandler(_restWire, null);
  });

  group('S-33601 restAlarmPlan', () {
    late _Clock clock;
    late WatchSessionEngine engine;
    late DiagnosticsLog log;

    Future<WatchLoggingState> surfaceFor({required int restPingSeconds}) async {
      engine = WatchSessionEngine(
        InMemoryWatchSessionStore(),
        clock: clock.call,
      );
      await engine.createSession(
        modality: 'resistance_lifting',
        exercises: [_slot('sx-bench', ['reps', 'sets', 'load'])],
      );
      return WatchLoggingState(
        engine: engine,
        clock: clock.call,
        units: WatchUnitPreferences(restPingSeconds: restPingSeconds),
        diagnostics: log,
      );
    }

    setUp(() {
      clock = _Clock(DateTime.utc(2026, 11, 28, 9));
      log = _log(clock);
    });

    test('S-33601 a running rest with a pause gives row, effective start, interval', () async {
      final surface = await surfaceFor(restPingSeconds: 30);
      await engine.startTimer(WatchTimerKind.rest);
      clock.advance(const Duration(seconds: 2));
      await engine.pauseTimer(kind: WatchTimerKind.rest);
      clock.advance(const Duration(seconds: 4));
      await engine.resumeTimer(kind: WatchTimerKind.rest);

      final rest = surface.timerFor(WatchTimerKind.rest)!;
      final plan = surface.restAlarmPlan();
      expect(plan, isNotNull);
      expect(plan!.restId, rest.recordId);
      expect(plan.startedAtMs, DateTime.utc(2026, 11, 28, 9).millisecondsSinceEpoch + 4000);
      expect(plan.intervalSeconds, 30);
    });

    test('S-33601 a paused rest is no plan', () async {
      final surface = await surfaceFor(restPingSeconds: 30);
      await engine.startTimer(WatchTimerKind.rest);
      clock.advance(const Duration(seconds: 2));
      await engine.pauseTimer(kind: WatchTimerKind.rest);
      expect(surface.restAlarmPlan(), isNull);
    });

    test('S-33601 a stopped rest is no plan', () async {
      final surface = await surfaceFor(restPingSeconds: 30);
      await engine.startTimer(WatchTimerKind.rest);
      await engine.stopTimer(kind: WatchTimerKind.rest);
      expect(surface.restAlarmPlan(), isNull);
    });

    test('S-33601 no rest at all is no plan', () async {
      final surface = await surfaceFor(restPingSeconds: 30);
      expect(surface.restAlarmPlan(), isNull);
    });

    test('S-33601 an interval of 0 is no plan', () async {
      final surface = await surfaceFor(restPingSeconds: 0);
      await engine.startTimer(WatchTimerKind.rest);
      expect(surface.restAlarmPlan(), isNull);
    });

    test('S-33601 an ended session is no plan', () async {
      final surface = await surfaceFor(restPingSeconds: 30);
      await engine.startTimer(WatchTimerKind.rest);
      await engine.finishSession();
      expect(surface.restAlarmPlan(), isNull);
    });
  });

  group('S-33602 WatchRestAlarm.sync', () {
    test('S-33602 arm once, repeat silently, disarm, re-arm', () async {
      final clock = _Clock(DateTime.utc(2026, 11, 28, 9));
      final channel = _FakeChannel();
      final alarm = WatchRestAlarm(channel, onFire: (_) {}, clock: clock.call);
      final planA = (
        restId: 'r-33602',
        startedAtMs: clock.now.millisecondsSinceEpoch,
        intervalSeconds: 30,
      );

      alarm.sync(planA);
      await alarm.settled;
      expect(alarm.isArmed, true);
      expect(channel.calls, ['fires', 'arm:${planA.startedAtMs}:30']);

      alarm.sync(planA);
      await alarm.settled;
      expect(channel.calls, ['fires', 'arm:${planA.startedAtMs}:30']);

      alarm.sync(null);
      await alarm.settled;
      expect(alarm.isArmed, false);
      expect(channel.calls, [
        'fires',
        'arm:${planA.startedAtMs}:30',
        'fires',
        'disarm',
      ]);

      alarm.sync(planA);
      await alarm.settled;
      expect(alarm.isArmed, true);
      expect(channel.calls, [
        'fires',
        'arm:${planA.startedAtMs}:30',
        'fires',
        'disarm',
        'fires',
        'arm:${planA.startedAtMs}:30',
      ]);
    });

    test('S-33602 an answer of false leaves the alarm unarmed', () async {
      final clock = _Clock(DateTime.utc(2026, 11, 28, 9));
      final channel = _FakeChannel()..answers.add(false);
      final alarm = WatchRestAlarm(channel, onFire: (_) {}, clock: clock.call);
      final planA = (
        restId: 'r-33602',
        startedAtMs: clock.now.millisecondsSinceEpoch,
        intervalSeconds: 30,
      );

      alarm.sync(planA);
      await alarm.settled;
      expect(alarm.isArmed, false);

      alarm.sync(planA);
      await alarm.settled;
      // The same plan inside the retry gap: no new call, still unarmed.
      expect(channel.calls, ['fires', 'arm:${planA.startedAtMs}:30']);
      expect(alarm.isArmed, false);
    });
  });

  group('S-33603 a changed plan re-arms once', () {
    test('S-33603 the interval changing mid-rest re-arms with the new interval', () async {
      final clock = _Clock(DateTime.utc(2026, 11, 28, 9));
      final channel = _FakeChannel();
      final alarm = WatchRestAlarm(channel, onFire: (_) {}, clock: clock.call);
      final start = clock.now.millisecondsSinceEpoch;
      final plan45 = (restId: 'r-33603', startedAtMs: start, intervalSeconds: 45);
      final plan60 = (restId: 'r-33603', startedAtMs: start, intervalSeconds: 60);

      alarm.sync(plan45);
      await alarm.settled;
      alarm.sync(plan60);
      await alarm.settled;

      expect(channel.calls, ['fires', 'arm:$start:45', 'fires', 'arm:$start:60']);
      expect(alarm.isArmed, true);
    });

    test('S-33603 a new rest with the same interval re-arms once', () async {
      final clock = _Clock(DateTime.utc(2026, 11, 28, 9));
      final channel = _FakeChannel();
      final alarm = WatchRestAlarm(channel, onFire: (_) {}, clock: clock.call);
      final start = clock.now.millisecondsSinceEpoch;
      final planOld = (restId: 'r-33603-old', startedAtMs: start, intervalSeconds: 45);
      final planNew = (restId: 'r-33603-new', startedAtMs: start + 90000, intervalSeconds: 45);

      alarm.sync(planOld);
      await alarm.settled;
      alarm.sync(planNew);
      await alarm.settled;

      expect(channel.calls, [
        'fires',
        'arm:$start:45',
        'fires',
        'arm:${start + 90000}:45',
      ]);
      expect(alarm.isArmed, true);
    });
  });

  group('S-33611 retries', () {
    test('S-33611 a refused plan is asked again 2 s apart until it is accepted', () async {
      final clock = _Clock(DateTime.utc(2026, 11, 28, 9));
      final channel = _FakeChannel()..answers.addAll([false, false, true]);
      final alarm = WatchRestAlarm(channel, onFire: (_) {}, clock: clock.call);
      final planA = (
        restId: 'r-33611',
        startedAtMs: clock.now.millisecondsSinceEpoch,
        intervalSeconds: 30,
      );
      final arm = 'arm:${planA.startedAtMs}:30';

      alarm.sync(planA);
      await alarm.settled;
      expect(alarm.isArmed, false);
      expect(channel.calls, ['fires', arm]);

      clock.advance(const Duration(seconds: 1));
      alarm.sync(planA);
      await alarm.settled;
      expect(channel.calls, ['fires', arm]);

      clock.advance(const Duration(seconds: 1));
      alarm.sync(planA);
      await alarm.settled;
      expect(alarm.isArmed, false);
      expect(channel.calls, ['fires', arm, 'fires', arm]);

      clock.advance(const Duration(seconds: 2));
      alarm.sync(planA);
      await alarm.settled;
      expect(alarm.isArmed, true);
      expect(channel.calls, ['fires', arm, 'fires', arm, 'fires', arm]);

      clock.advance(const Duration(seconds: 6));
      alarm.sync(planA);
      await alarm.settled;
      expect(channel.calls, ['fires', arm, 'fires', arm, 'fires', arm]);
      expect(alarm.isArmed, true);
    });

    test('S-33611 after 5 retries it stops asking; a new plan starts the count again', () async {
      final clock = _Clock(DateTime.utc(2026, 11, 28, 9));
      final channel = _FakeChannel()..answers.addAll(List.filled(20, false));
      final alarm = WatchRestAlarm(channel, onFire: (_) {}, clock: clock.call);
      final start = clock.now.millisecondsSinceEpoch;
      final planA = (restId: 'r-33611', startedAtMs: start, intervalSeconds: 30);
      final armA = 'arm:$start:30';
      final planB = (restId: 'r-33611-b', startedAtMs: start + 60000, intervalSeconds: 45);
      final armB = 'arm:${start + 60000}:45';

      // Six asks in all: the first, then five retries, each 2 s after the last.
      alarm.sync(planA);
      await alarm.settled;
      for (var ask = 1; ask <= 5; ask++) {
        clock.advance(const Duration(seconds: 2));
        alarm.sync(planA);
        await alarm.settled;
      }
      expect(channel.calls, List.filled(6, 'fires').expand((f) => [f, armA]).toList());
      expect(alarm.isArmed, false);

      clock.advance(const Duration(seconds: 10));
      alarm.sync(planA);
      await alarm.settled;
      expect(channel.calls, List.filled(6, 'fires').expand((f) => [f, armA]).toList());

      // A different plan restarts the count: its first ask, then five of its
      // own retries, then silence once its count is exhausted too.
      alarm.sync(planB);
      await alarm.settled;
      expect(channel.calls, [...List.filled(6, 'fires').expand((f) => [f, armA]), 'fires', armB]);

      for (var ask = 1; ask <= 5; ask++) {
        clock.advance(const Duration(seconds: 2));
        alarm.sync(planB);
        await alarm.settled;
      }
      expect(
        channel.calls,
        [
          ...List.filled(6, 'fires').expand((f) => [f, armA]),
          ...List.filled(6, 'fires').expand((f) => [f, armB]),
        ],
      );

      clock.advance(const Duration(seconds: 10));
      alarm.sync(planB);
      await alarm.settled;
      expect(
        channel.calls,
        [
          ...List.filled(6, 'fires').expand((f) => [f, armA]),
          ...List.filled(6, 'fires').expand((f) => [f, armB]),
        ],
      );
    });

    test('S-33611 a sync while an ask is still in flight adds no call', () async {
      final clock = _Clock(DateTime.utc(2026, 11, 28, 9));
      final channel = _FakeChannel();
      final alarm = WatchRestAlarm(channel, onFire: (_) {}, clock: clock.call);
      final start = clock.now.millisecondsSinceEpoch;
      final planA = (restId: 'r-33611', startedAtMs: start, intervalSeconds: 45);
      final gate = Completer<bool>();
      channel.gate = gate;

      alarm.sync(planA);
      await pumpEventQueue();
      clock.advance(const Duration(seconds: 3));
      alarm.sync(planA);
      await pumpEventQueue();
      expect(channel.calls, ['fires', 'arm:$start:45']);
      gate.complete(true);
      await alarm.settled;

      expect(channel.calls, ['fires', 'arm:$start:45']);
      expect(alarm.isArmed, true);
    });
  });

  group('S-33607 the rest screen while the alarm is armed', () {
    late _Clock clock;
    late WatchSessionEngine engine;
    late _RecordingHaptics haptics;
    late DiagnosticsLog log;
    late WatchLoggingState surface;

    setUp(() {
      clock = _Clock(DateTime.utc(2026, 11, 28, 9));
      haptics = _RecordingHaptics();
      log = _log(clock);
    });

    Future<void> startRest({required int restPingSeconds}) async {
      engine = WatchSessionEngine(
        InMemoryWatchSessionStore(),
        clock: clock.call,
      );
      await engine.createSession(
        modality: 'resistance_lifting',
        exercises: [_slot('sx-bench', ['reps', 'sets', 'load'])],
      );
      surface = WatchLoggingState(
        engine: engine,
        clock: clock.call,
        units: WatchUnitPreferences(restPingSeconds: restPingSeconds),
        diagnostics: log,
      );
      await engine.startTimer(WatchTimerKind.rest);
    }

    testWidgets('S-33607 armed: nothing plays, and letting go does not owe the old boundary', (
      tester,
    ) async {
      Future<void> tick() async {
        clock.advance(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
      }

      await startRest(restPingSeconds: 30);
      var armed = true;
      await tester.pumpWidget(
        MaterialApp(
          home: WatchRestScreen(
            state: surface,
            onNext: () {},
            haptics: haptics,
            pingArmed: () => armed,
          ),
        ),
      );
      await tester.pump();

      for (var elapsed = 1; elapsed <= 31; elapsed++) {
        await tick();
      }
      expect(haptics.restPings, 0);
      expect(_ofKind(log, 'rest_ping'), isEmpty);

      armed = false;
      await tick();
      expect(haptics.restPings, 0);
      expect(_ofKind(log, 'rest_ping'), isEmpty);

      for (var elapsed = 33; elapsed <= 60; elapsed++) {
        await tick();
      }
      expect(haptics.restPings, 1);
      final pings = _ofKind(log, 'rest_ping');
      expect(pings, hasLength(1));
      expect(pings.single.detail, 'boundary=60s elapsed=60s late=0s');
      expect(pings.single.session, engine.session!.sessionId);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('S-33607 disarmed from the start the screen pings at the boundary as before', (
      tester,
    ) async {
      Future<void> tick() async {
        clock.advance(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
      }
      await startRest(restPingSeconds: 30);
      await tester.pumpWidget(
        MaterialApp(
          home: WatchRestScreen(
            state: surface,
            onNext: () {},
            haptics: haptics,
            pingArmed: () => false,
          ),
        ),
      );
      await tester.pump();

      for (var elapsed = 1; elapsed <= 30; elapsed++) {
        await tick();
      }
      expect(haptics.restPings, 1);
      final pings = _ofKind(log, 'rest_ping');
      expect(pings, hasLength(1));
      expect(pings.single.detail, 'boundary=30s elapsed=30s late=0s');

      await tick();
      expect(haptics.restPings, 1);
      expect(_ofKind(log, 'rest_ping'), hasLength(1));

      await tester.pumpWidget(const SizedBox());
    });
  });

  group('S-33608 the real channel client', () {
    const channel = WearRestAlarmChannel();

    test('S-33608 arm sends exactly the two numbers and answers the native answer', () async {
      final seen = <String, Object?>{};
      _messenger.setMockMethodCallHandler(_restWire, (call) async {
        seen[call.method] = call.arguments;
        return true;
      });
      expect(
        await channel.arm(startedAtMs: 1234567890123, intervalSeconds: 45),
        true,
      );
      expect(seen['arm'], {'startedAtMs': 1234567890123, 'intervalSeconds': 45});

      _messenger.setMockMethodCallHandler(_restWire, (call) async => false);
      expect(
        await channel.arm(startedAtMs: 1234567890123, intervalSeconds: 45),
        false,
      );

      _messenger.setMockMethodCallHandler(_restWire, (call) async => null);
      expect(
        await channel.arm(startedAtMs: 1234567890123, intervalSeconds: 45),
        false,
      );
    });

    test('S-33608 a throwing handler reads as false, silence and no fires', () async {
      _messenger.setMockMethodCallHandler(_restWire, (call) async {
        throw PlatformException(code: 'x');
      });
      expect(
        await channel.arm(startedAtMs: 1234567890123, intervalSeconds: 45),
        false,
      );
      await channel.disarm();
      expect(await channel.fires(), isEmpty);
    });

    test('S-33608 a missing native half reads as false, silence and no fires', () async {
      expect(
        await channel.arm(startedAtMs: 1234567890123, intervalSeconds: 45),
        false,
      );
      await channel.disarm();
      expect(await channel.fires(), isEmpty);
    });

    test('S-33608 fires parses good pings in order and skips malformed entries', () async {
      _messenger.setMockMethodCallHandler(_restWire, (call) async {
        return <Object?>[
          <String, Object?>{'boundarySeconds': 60, 'lateMs': 130},
          'x',
          <String, Object?>{'boundarySeconds': 60},
          <String, Object?>{'boundarySeconds': 90, 'lateMs': 5},
        ];
      });
      final pings = await channel.fires();
      expect(pings, hasLength(2));
      expect(pings[0].boundarySeconds, 60);
      expect(pings[0].lateMs, 130);
      expect(pings[1].boundarySeconds, 90);
      expect(pings[1].lateMs, 5);
    });

    test('S-33608 a non-list answer reads as no fires', () async {
      _messenger.setMockMethodCallHandler(_restWire, (call) async => 'nope');
      expect(await channel.fires(), isEmpty);
    });
  });

  group('S-33609 native fires into the log', () {
    late _Clock clock;
    late WatchSessionEngine engine;
    late DiagnosticsLog log;
    late WatchLoggingState surface;

    setUp(() {
      clock = _Clock(DateTime.utc(2026, 11, 28, 9));
      log = _log(clock);
    });

    Future<WatchLoggingState> surfaceFor() async {
      engine = WatchSessionEngine(
        InMemoryWatchSessionStore(),
        clock: clock.call,
      );
      await engine.createSession(
        modality: 'resistance_lifting',
        exercises: [_slot('sx-bench', ['reps', 'sets', 'load'])],
      );
      return WatchLoggingState(
        engine: engine,
        clock: clock.call,
        units: const WatchUnitPreferences(restPingSeconds: 30),
        diagnostics: log,
      );
    }

    const ping1 = WatchNativePing(boundarySeconds: 60, lateMs: 130);
    const ping2 = WatchNativePing(boundarySeconds: 90, lateMs: 5);

    test('S-33609 two native fires write two path=native lines in order', () async {
      surface = await surfaceFor();
      surface.noteNativeRestPing(ping1);
      surface.noteNativeRestPing(ping2);

      final pings = _ofKind(log, 'rest_ping');
      expect(pings, hasLength(2));
      expect(pings[0].detail, 'boundary=60s late=130ms path=native');
      expect(pings[0].session, engine.session!.sessionId);
      expect(pings[1].detail, 'boundary=90s late=5ms path=native');
      expect(pings[1].session, engine.session!.sessionId);
    });

    test('S-33609 a surface with no log takes a native ping in silence', () async {
      engine = WatchSessionEngine(
        InMemoryWatchSessionStore(),
        clock: clock.call,
      );
      final bare = WatchLoggingState(
        engine: engine,
        clock: clock.call,
        units: const WatchUnitPreferences(restPingSeconds: 30),
      );
      bare.noteNativeRestPing(ping1);
      expect(_ofKind(log, 'rest_ping'), isEmpty);
    });

    test('S-33609 collect drains the native fires into the log', () async {
      surface = await surfaceFor();
      final channel = _FakeChannel()..pending = [ping1, ping2];
      final alarm = WatchRestAlarm(
        channel,
        onFire: surface.noteNativeRestPing,
        clock: clock.call,
      );

      await alarm.collect();
      final pings = _ofKind(log, 'rest_ping');
      expect(pings, hasLength(2));
      expect(pings[0].detail, 'boundary=60s late=130ms path=native');
      expect(pings[1].detail, 'boundary=90s late=5ms path=native');

      await alarm.collect();
      expect(_ofKind(log, 'rest_ping'), hasLength(2));
    });

    test('S-33609 a re-arm drains the fires before it arms', () async {
      surface = await surfaceFor();
      final channel = _FakeChannel()..pending = [ping1, ping2];
      final alarm = WatchRestAlarm(
        channel,
        onFire: surface.noteNativeRestPing,
        clock: clock.call,
      );
      final start = clock.now.millisecondsSinceEpoch;

      alarm.sync((restId: 'r-33609', startedAtMs: start, intervalSeconds: 45));
      await alarm.settled;

      expect(channel.calls, ['fires', 'arm:$start:45']);
      final pings = _ofKind(log, 'rest_ping');
      expect(pings, hasLength(2));
      expect(pings[0].detail, 'boundary=60s late=130ms path=native');
      expect(pings[1].detail, 'boundary=90s late=5ms path=native');
    });
  });

  group('S-33610 the shell', () {
    // Built inside the test body, never in `setUp`: a harness made outside the
    // fake-async zone has futures that never complete under `testWidgets`.
    late _Harness harness;

    Future<void> open(WidgetTester tester, {WatchRestAlarmChannel? restAlarm}) async {
      harness = _Harness();
      await tester.pumpWidget(harness.app(restAlarm: restAlarm));
      await _pumpSome(tester);
    }

    testWidgets('S-33610 the shell arms once for the running rest and stays silent on repeats', (
      tester,
    ) async {
      final channel = _FakeChannel();
      await open(tester, restAlarm: channel);
      await harness.startSession();
      await harness.engine.startTimer(WatchTimerKind.rest);

      final rest = harness.engine.timerFor(WatchTimerKind.rest)!;
      final startMs = rest.startedAt.millisecondsSinceEpoch + rest.accumulatedPauseMs;

      await harness.poke(tester);
      expect(channel.calls, contains('arm:$startMs:30'));
      expect(
        channel.calls.where((call) => call == 'arm:$startMs:30'),
        hasLength(1),
      );

      for (var tick = 0; tick < 3; tick++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await harness.poke(tester);
      await harness.poke(tester);
      expect(
        channel.calls.where((call) => call == 'arm:$startMs:30'),
        hasLength(1),
      );
      expect(channel.calls.where((call) => call.startsWith('arm:')), hasLength(1));

      await tester.pumpWidget(const SizedBox());
      await _pumpSome(tester);
    });

    testWidgets('S-33610 the shell disarms when the rest ends and when the session ends', (
      tester,
    ) async {
      final channel = _FakeChannel();
      await open(tester, restAlarm: channel);
      await harness.startSession();
      await harness.engine.startTimer(WatchTimerKind.rest);
      await harness.poke(tester);

      final first = harness.engine.timerFor(WatchTimerKind.rest)!;
      final start1 = first.startedAt.millisecondsSinceEpoch + first.accumulatedPauseMs;
      expect(channel.calls, contains('arm:$start1:30'));

      await harness.engine.stopTimer(kind: WatchTimerKind.rest);
      await harness.poke(tester);
      expect(channel.calls, contains('disarm'));
      expect(channel.calls.where((call) => call.startsWith('arm:')), hasLength(1));
      expect(channel.calls.last, 'disarm');

      await harness.engine.startTimer(WatchTimerKind.rest);
      await harness.poke(tester);
      final second = harness.engine.timerFor(WatchTimerKind.rest)!;
      final start2 = second.startedAt.millisecondsSinceEpoch + second.accumulatedPauseMs;
      expect(channel.calls, contains('arm:$start2:30'));
      expect(channel.calls.where((call) => call.startsWith('arm:')), hasLength(2));

      await harness.engine.finishSession();
      await harness.poke(tester);
      expect(channel.calls, contains('disarm'));
      expect(channel.calls.last, 'disarm');
      expect(channel.calls.where((call) => call.startsWith('arm:')), hasLength(2));

      await tester.pumpWidget(const SizedBox());
      await _pumpSome(tester);
    });

    testWidgets('S-33610 disposing the shell during a rest disarms last', (tester) async {
      final channel = _FakeChannel();
      await open(tester, restAlarm: channel);
      await harness.startSession();
      await harness.engine.startTimer(WatchTimerKind.rest);
      await harness.poke(tester);
      final armCount = channel.calls.where((call) => call.startsWith('arm:')).length;
      expect(armCount, 1);

      await tester.pumpWidget(const SizedBox());
      await _pumpSome(tester);
      expect(channel.calls.last, 'disarm');
      expect(channel.calls.where((call) => call.startsWith('arm:')), hasLength(1));
    });

    testWidgets('S-33610 with no channel the shell runs and shows the rest screen', (tester) async {
      await open(tester);
      await harness.startSession();
      await harness.engine.startTimer(WatchTimerKind.rest);
      await harness.poke(tester);

      expect(tester.takeException(), isNull);
      expect(find.byType(WatchRestScreen), findsOneWidget);
    });
  });
}

/// The shell harness: an in-memory store, a fake link and nothing else, so the
/// shell runs without Hive, a paired watch or sensors (copied from
/// `test/wear_permissions_up_front_test.dart`, with sensors left null).
class _Harness {
  _Harness()
    : store = InMemoryWatchSessionStore(),
      transport = WearWatchTransport(link: WatchLink()) {
    engine = WatchSessionEngine(store, onEmit: transport.send);
    paths = WatchSessionStartPaths(engine: engine, store: store);
    nutrition = WatchNutritionState(engine: engine, store: store);
    orchestrator = WatchSyncOrchestrator(
      transport: transport,
      paths: paths,
      engine: engine,
      nutrition: nutrition,
    );
  }

  final InMemoryWatchSessionStore store;
  final WearWatchTransport transport;
  late final WatchSessionEngine engine;
  late final WatchSessionStartPaths paths;
  late final WatchNutritionState nutrition;
  late final WatchSyncOrchestrator orchestrator;

  Widget app({WatchRestAlarmChannel? restAlarm}) => WearApp(
    engine: engine,
    paths: paths,
    nutrition: nutrition,
    orchestrator: orchestrator,
    transport: transport,
    units: const WatchUnitPreferences(restPingSeconds: 30),
    restAlarm: restAlarm,
  );

  Future<void> startSession() => engine.createSession(
    modality: 'resistance_lifting',
    exercises: <Map<String, Object?>>[
      _slot('sx-bench', ['reps', 'sets', 'load']),
    ],
  );

  /// Hands the shell a frame the way the radio does, so it re-reads the engine
  /// (a type nobody handles is the smallest one).
  Future<void> poke(WidgetTester tester) async {
    final turn = transport.deliver(<String, Object?>{'type': 'probe_down'});
    await _pumpSome(tester);
    await turn;
    await _pumpSome(tester);
  }
}

Future<void> _pumpSome(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
}
