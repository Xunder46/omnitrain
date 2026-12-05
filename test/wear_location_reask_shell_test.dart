// A jump reaches the recorder through the shell (plan 319, D-31909, S-31916).
//   S-31916 a jump from the lift to the run asks location once and shows the
//           refusal
//   S-31916 a granted location starts measuring when the run is reached
//   S-31916 a session that starts on the run asks at start, not again on a poke
//   S-31916 a step that runs after the session finished asks nothing (D09)
//   S-31916 a step that runs after the session was replaced asks only once (D12)
//
// Mock-first: an in-memory store, a fake link and never a real
// `Future.delayed` inside `testWidgets` (FakeAsync would hang on it). The shell
// owns a 1 s periodic timer, so `pumpAndSettle` is never used. A move through
// the engine reaches the shell the way a phone's move does: the test hands the
// shell a frame (`poke`), and every arrival ends in the shell's `_syncTicker`.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain_watch_link/omnitrain_watch_link.dart';

import 'package:omnitrain/watch/app/wear_app.dart';
import 'package:omnitrain/watch/app/wear_watch_transport.dart';
import 'package:omnitrain/watch/nutrition/watch_nutrition_state.dart';
import 'package:omnitrain/watch/sensors/watch_platform_workout.dart';
import 'package:omnitrain/watch/sensors/watch_sensor_recording.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_records.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/start/watch_session_start_paths.dart';
import 'package:omnitrain/watch/start/watch_sync_orchestrator.dart';

const MethodChannel _methods = MethodChannel('omnitrain/watch_link/methods');
const EventChannel _events = EventChannel('omnitrain/watch_link/events');

TestDefaultBinaryMessenger get _messenger =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

/// A source the test drives by hand: one controller per `heartRate()` call, so
/// each listener's life is visible, and one controller for the location fixes
/// the run's subscription receives.
class _FakeSensors implements WatchSensorSource {
  _FakeSensors({
    this.locationAnswer = WatchSensorPermission.denied,
    this.heartGate,
  });

  /// Heart rate is granted in every scenario here; only location varies.
  final WatchSensorPermission heart = WatchSensorPermission.granted;

  /// Named `locationAnswer` rather than `location`: the interface's
  /// `location()` would collide.
  final WatchSensorPermission locationAnswer;

  final List<StreamController<double>> controllers = [];

  final StreamController<WatchLocationFix> fixes =
      StreamController<WatchLocationFix>(
        onCancel: () => Future<void>.value(),
      );

  int permissionAsks = 0;
  int locationAsks = 0;
  int locationSubscriptions = 0;

  /// When set, the heart-rate answer waits until the test completes the gate:
  /// the lane's start step then stays busy while the test sets up the window a
  /// later lane step runs in (10 ms pumps only while the gate is closed).
  Completer<void>? heartGate;

  bool get listening => controllers.isNotEmpty && controllers.last.hasListener;

  @override
  Future<WatchSensorPermission> heartRatePermission() async {
    permissionAsks++;
    final gate = heartGate;
    if (gate != null) await gate.future;
    return heart;
  }

  @override
  Future<WatchSensorPermission> locationPermission() async {
    locationAsks++;
    return locationAnswer;
  }

  @override
  Stream<double> heartRate() {
    final controller = StreamController<double>(
      onCancel: () => Future<void>.value(),
    );
    controllers.add(controller);
    return controller.stream;
  }

  @override
  Stream<WatchLocationFix> location() {
    locationSubscriptions++;
    return fixes.stream;
  }
}

/// Counts how many times the shell stops the sensors.
class _CountingSensors extends WatchSessionSensors {
  _CountingSensors({required super.platform, required super.recorder});

  int stops = 0;

  @override
  Future<void> stop() {
    stops++;
    return super.stop();
  }
}

/// A platform workout that opens nothing, so the shell tests stay off channels.
class _NoWorkout implements WatchPlatformWorkoutStore {
  const _NoWorkout();

  @override
  Future<void> begin(String activityType) async {}

  @override
  Future<void> end() async {}

  @override
  Future<List<String>> inProgressActivityTypes() async => const [];
}

class _Harness {
  _Harness(this.source, {WatchPlatformWorkoutStore? workout})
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
    sensors = _CountingSensors(
      platform: WatchPlatformWorkout(store: workout ?? const _NoWorkout()),
      recorder: WatchSensorRecorder(engine: engine, source: source),
    );
  }

  final _FakeSensors source;
  final InMemoryWatchSessionStore store;
  final WearWatchTransport transport;
  late final WatchSessionEngine engine;
  late final WatchSessionStartPaths paths;
  late final WatchNutritionState nutrition;
  late final WatchSyncOrchestrator orchestrator;
  late final _CountingSensors sensors;

  Widget app() => WearApp(
    engine: engine,
    paths: paths,
    nutrition: nutrition,
    orchestrator: orchestrator,
    transport: transport,
    sensors: sensors,
  );

  /// A lift first, then a run: a session that starts where location is never
  /// called for, with the run one jump away. `runFirst` starts it on the run.
  Future<void> startSession({bool runFirst = false}) {
    final lift = <String, Object?>{
      'sessionExerciseId': 'sx-a',
      'exerciseId': 'ex-a',
      'name': 'Alpha Press',
      'capabilities': <String>['reps', 'sets', 'load'],
    };
    final run = <String, Object?>{
      'sessionExerciseId': 'sx-r',
      'exerciseId': 'ex-r',
      'name': 'Run Alpha',
      'capabilities': <String>['distance', 'time'],
    };
    return engine.createSession(
      modality: 'resistance_lifting',
      exercises: runFirst
          ? <Map<String, Object?>>[run, lift]
          : <Map<String, Object?>>[lift, run],
    );
  }

  /// Hands the shell a frame the way the radio does, so it re-reads the engine:
  /// every arrival ends in the shell's `_syncTicker`, whatever the frame is (a
  /// type nobody handles is the smallest one).
  Future<void> poke(WidgetTester tester) async {
    await transport.deliver(<String, Object?>{'type': 'probe_down'});
    await _pumpSome(tester);
  }
}

Future<void> _pumpSome(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
}

Future<void> _open(WidgetTester tester, _Harness harness) async {
  await tester.pumpWidget(harness.app());
  await _pumpSome(tester);
}

void _setView(WidgetTester tester, double width, double height) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.reset);
}

void main() {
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
  });

  testWidgets(
    'S-31916 a jump from the lift to the run asks location once and shows the refusal',
    (tester) async {
      _setView(tester, 227, 227);
      final harness = _Harness(_FakeSensors());
      await _open(tester, harness);
      await harness.startSession();
      await harness.poke(tester);

      expect(harness.source.locationAsks, 0);
      expect(find.text('No distance, location permission is off'), findsNothing);

      await harness.engine.selectExercise('sx-r');
      await harness.poke(tester);

      expect(harness.source.locationAsks, 1);
      expect(
        find.text('No distance, location permission is off'),
        findsOneWidget,
      );

      await harness.engine.selectExercise('sx-a');
      await harness.poke(tester);

      expect(find.text('No distance, location permission is off'), findsNothing);
      expect(harness.source.locationAsks, 1);

      await harness.engine.selectExercise('sx-r');
      await harness.poke(tester);
      await harness.poke(tester);

      expect(
        find.text('No distance, location permission is off'),
        findsOneWidget,
      );
      expect(harness.source.locationAsks, 1, reason: 'asked once per session');
    },
  );

  testWidgets(
    'S-31916 a granted location starts measuring when the run is reached',
    (tester) async {
      _setView(tester, 227, 227);
      final harness = _Harness(
        _FakeSensors(locationAnswer: WatchSensorPermission.granted),
      );
      await _open(tester, harness);
      await harness.startSession();
      await harness.poke(tester);

      expect(harness.source.locationSubscriptions, 0);

      await harness.engine.selectExercise('sx-r');
      await harness.poke(tester);

      expect(harness.source.locationSubscriptions, 1);
      harness.source.fixes.add(const WatchLocationFix(distanceMeters: 800));
      await _pumpSome(tester);
      expect(harness.engine.newestSensorSample(WatchSensorKind.gps)?.value, 800);

      await harness.engine.selectExercise('sx-a');
      await harness.poke(tester);
      await harness.engine.selectExercise('sx-r');
      await harness.poke(tester);

      expect(harness.source.locationSubscriptions, 1, reason: 'the latch holds');
    },
  );

  testWidgets(
    'S-31916 a session that starts on the run asks at start, not again on a poke',
    (tester) async {
      _setView(tester, 227, 227);
      final harness = _Harness(_FakeSensors());
      await _open(tester, harness);
      await harness.startSession(runFirst: true);
      await harness.poke(tester);

      expect(harness.source.locationAsks, 1);

      await harness.poke(tester);
      await harness.poke(tester);

      expect(harness.source.locationAsks, 1);
    },
  );

  testWidgets(
    'S-31916 a step that runs after the session finished asks nothing (D09)',
    (tester) async {
      _setView(tester, 227, 227);
      final harness = _Harness(_FakeSensors(heartGate: Completer<void>()));
      await _open(tester, harness);
      await harness.startSession();
      await harness.poke(tester);

      // The start step now waits at the heart-rate gate; the lane is busy.
      await harness.engine.selectExercise('sx-r');
      await harness.poke(tester);

      // A `sessionChanged` step is queued behind the gated start step. The
      // shell has not seen the end yet, so `_sensedSession` is still the id.
      await harness.engine.finishSession();
      harness.source.heartGate!.complete();
      await _pumpSome(tester);

      // The step runs after the session finished: with the guard it sees a
      // session that is no longer active and skips.
      expect(harness.source.locationAsks, 0);

      await harness.poke(tester);
      expect(harness.source.locationAsks, 0);
    },
  );

  testWidgets(
    'S-31916 a step that runs after the session was replaced asks only once (D12)',
    (tester) async {
      _setView(tester, 227, 227);
      final harness = _Harness(_FakeSensors(heartGate: Completer<void>()));
      await _open(tester, harness);
      await harness.startSession();
      await harness.poke(tester);

      // The start step now waits at the heart-rate gate; the lane is busy.
      await harness.engine.selectExercise('sx-r');
      await harness.poke(tester);

      // A `sessionChanged` step is queued behind the gated start step. The
      // session is then finished and replaced by a second one, started on the
      // run, without the shell seeing any of it.
      await harness.engine.finishSession();
      await harness.startSession(runFirst: true);
      harness.source.heartGate!.complete();
      await _pumpSome(tester);

      await harness.poke(tester);

      // The stale step must not ask for the new session before its own start
      // does: the shell's start for session 2 is the one location ask.
      expect(harness.source.locationAsks, 1);
    },
  );
}
