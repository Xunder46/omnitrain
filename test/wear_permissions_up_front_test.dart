// The wrist asks the two Health questions at launch, before any workout
// (plan 339, D-33901..D-33905).
//
//   S-33901 a first launch asks heart rate then activity, before any session
//   S-33902 a first workout after both were granted asks nothing at begin but
//           notifications
//   S-33903 a heart-rate refusal shows the Start screen's Health line, and a
//           fresh launch shows it again
//   S-33904 heart rate granted: no line
//   S-33905 the pinned Health sentence
//   S-33906 an activity-only refusal skips the calories, not the workout
//   S-33907 the real source's refusal latch and the not-remembered
//           `unavailable` answer
//   S-33908 a launch restoring an active session asks nothing of its own
//   S-33909 a never-answering and a throwing source leave the launch standing
//   S-33910 the launch wiring (source scan)
//   S-33911 the recorder's `askHealthAccess` keeps the heart-rate answer and
//           still asks activity
//   S-33912 the Health line is reachable in both layouts
//
// Mock-first: an in-memory store, a fake platform that models the permission
// prompts, and never a real `Future.delayed` inside `testWidgets`. The shell
// owns a 1 s periodic timer, so `pumpAndSettle` is never used.

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain_watch_link/omnitrain_watch_link.dart';

import 'package:omnitrain/watch/app/wear_app.dart';
import 'package:omnitrain/watch/app/wear_watch_transport.dart';
import 'package:omnitrain/watch/nutrition/watch_nutrition_state.dart';
import 'package:omnitrain/watch/sensors/watch_platform_workout.dart';
import 'package:omnitrain/watch/sensors/watch_sensor_notice_copy.dart';
import 'package:omnitrain/watch/sensors/watch_sensor_recording.dart';
import 'package:omnitrain/watch/sensors/wear_sensor_source.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/start/watch_session_start_paths.dart';
import 'package:omnitrain/watch/start/watch_start_screen.dart';
import 'package:omnitrain/watch/start/watch_sync_orchestrator.dart';

const MethodChannel _methods = MethodChannel('omnitrain/watch_link/methods');
const EventChannel _events = EventChannel('omnitrain/watch_link/events');
const MethodChannel _sensorMethods = MethodChannel(
  WearSensorSource.methodsName,
);
const MethodChannel _workoutMethods = MethodChannel(
  WearPlatformWorkoutStore.methodsName,
);

const String _healthAccessOffSentence =
    "Health access is off. Turn it on in the phone's Health settings.";

TestDefaultBinaryMessenger get _messenger =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

/// A fake platform, modelling what a real wrist does with a permission:
/// a call whose state is undetermined — or was refused (Android asks again
/// after a first refusal) — shows the platform's question; a call whose state
/// is granted answers without asking; the answer becomes the state.
class _Source
    implements WatchSensorSource, WatchEnergySource, WatchNotificationSource {
  _Source({
    this.heart = WatchSensorPermission.granted,
    this.activity = WatchSensorPermission.granted,
    this.heartNever = false,
    this.heartGate,
    this.heartThrows = false,
    this.activityThrows = false,
  });

  final WatchSensorPermission heart;
  final WatchSensorPermission activity;
  final bool heartNever;

  /// When given, the heart-rate question answers when the test completes it.
  final Completer<WatchSensorPermission>? heartGate;
  final bool heartThrows;
  final bool activityThrows;

  final List<String> prompts = [];
  int heartCalls = 0;
  int activityCalls = 0;
  int notificationCalls = 0;

  final Map<String, WatchSensorPermission> _status = {};

  WatchSensorPermission _decide(String name, WatchSensorPermission answer) {
    final status = _status[name];
    if (status == null || status == WatchSensorPermission.denied) {
      prompts.add(name);
    }
    _status[name] = answer;
    return answer;
  }

  @override
  Future<WatchSensorPermission> heartRatePermission() async {
    heartCalls++;
    if (heartThrows) throw StateError('heart rate service is down');
    if (heartNever) return Completer<WatchSensorPermission>().future;
    final gate = heartGate;
    if (gate != null) return _decide('heartRate', await gate.future);
    return _decide('heartRate', heart);
  }

  @override
  Future<WatchSensorPermission> activeEnergyPermission() async {
    activityCalls++;
    if (activityThrows) throw StateError('energy service is down');
    return _decide('activity', activity);
  }

  @override
  Future<WatchSensorPermission> notificationPermission() async =>
      _decide('notification', WatchSensorPermission.granted);

  @override
  Future<WatchSensorPermission> locationPermission() async =>
      WatchSensorPermission.unavailable;

  final List<StreamController<double>> heartControllers = [];
  final List<StreamController<double>> energyControllers = [];

  bool get heartListening =>
      heartControllers.isNotEmpty && heartControllers.last.hasListener;

  bool get energyListening =>
      energyControllers.isNotEmpty && energyControllers.last.hasListener;

  @override
  Stream<double> heartRate() {
    final controller = StreamController<double>(
      onCancel: () => Future<void>.value(),
    );
    heartControllers.add(controller);
    return controller.stream;
  }

  @override
  Stream<double> activeEnergy() {
    final controller = StreamController<double>(
      onCancel: () => Future<void>.value(),
    );
    energyControllers.add(controller);
    return controller.stream;
  }

  @override
  Stream<WatchLocationFix> location() => const Stream.empty();
}

/// A platform workout that opens nothing, so most tests stay off channels.
class _NoWorkout implements WatchPlatformWorkoutStore {
  const _NoWorkout();

  @override
  Future<void> begin(String activityType) async {}

  @override
  Future<void> end() async {}

  @override
  Future<List<String>> inProgressActivityTypes() async => const [];
}

/// Sensors whose up-front question fails past the recorder's own guard.
class _ThrowingAskSensors extends WatchSessionSensors {
  _ThrowingAskSensors({required super.platform, required super.recorder});

  @override
  Future<void> askHealthAccess() async => throw StateError('ask failed');
}

class _Harness {
  _Harness(
    this.source, {
    WatchPlatformWorkoutStore? workout,
    bool askThrows = false,
  }) : store = InMemoryWatchSessionStore(),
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
    final platform = WatchPlatformWorkout(store: workout ?? const _NoWorkout());
    final recorder = WatchSensorRecorder(engine: engine, source: source);
    sensors = askThrows
        ? _ThrowingAskSensors(platform: platform, recorder: recorder)
        : WatchSessionSensors(platform: platform, recorder: recorder);
  }

  final _Source source;
  final InMemoryWatchSessionStore store;
  final WearWatchTransport transport;
  late final WatchSessionEngine engine;
  late final WatchSessionStartPaths paths;
  late final WatchNutritionState nutrition;
  late final WatchSyncOrchestrator orchestrator;
  late final WatchSessionSensors sensors;

  Widget app() => WearApp(
    engine: engine,
    paths: paths,
    nutrition: nutrition,
    orchestrator: orchestrator,
    transport: transport,
    sensors: sensors,
  );

  Future<void> startSession() => engine.createSession(
    modality: 'resistance_lifting',
    exercises: <Map<String, Object?>>[
      <String, Object?>{
        'sessionExerciseId': 's-339a',
        'exerciseId': 'ex-s-339a',
        'name': 'Bench Press S-339a',
        'capabilities': <String>['reps', 'sets', 'load'],
      },
    ],
  );

  /// Hands the shell a frame the way the radio does, so it re-reads the engine
  /// (a type nobody handles is the smallest one).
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
    _messenger.setMockMethodCallHandler(_sensorMethods, null);
    _messenger.setMockMethodCallHandler(_workoutMethods, null);
  });

  testWidgets('S-33901 a first launch asks heart rate then activity', (
    tester,
  ) async {
    final harness = _Harness(_Source());

    await _open(tester, harness);

    expect(harness.source.prompts, ['heartRate', 'activity']);
    expect(harness.engine.session, isNull);
  });

  testWidgets('S-33902 begin asks only notifications after both were granted', (
    tester,
  ) async {
    final source = _Source();
    final workoutCalls = <String>[];
    _messenger.setMockMethodCallHandler(_workoutMethods, (call) async {
      workoutCalls.add(call.method);
      return switch (call.method) {
        'begin' => true,
        'inProgress' => <Object?>[],
        _ => null,
      };
    });
    final harness = _Harness(
      source,
      workout: WearPlatformWorkoutStore(
        source: source,
        methods: _workoutMethods,
      ),
    );

    await _open(tester, harness);
    final atLaunch = List.of(source.prompts);
    expect(atLaunch, ['heartRate', 'activity']);

    await harness.startSession();
    await harness.poke(tester);

    expect(workoutCalls.where((name) => name == 'begin'), ['begin']);
    expect(source.prompts, [...atLaunch, 'notification']);
  });

  testWidgets(
    'S-33903 a heart-rate refusal shows the line, launch after launch',
    (tester) async {
      final harness = _Harness(_Source(heart: WatchSensorPermission.denied));
      await _open(tester, harness);
      expect(find.byKey(WatchStartScreen.healthAccessKey), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await _pumpSome(tester);

      final again = _Harness(_Source(heart: WatchSensorPermission.denied));
      await _open(tester, again);
      expect(find.byKey(WatchStartScreen.healthAccessKey), findsOneWidget);
    },
  );

  testWidgets('S-33904 heart rate granted: no Health line', (tester) async {
    final harness = _Harness(_Source());
    await _open(tester, harness);

    expect(find.byKey(WatchStartScreen.healthAccessKey), findsNothing);
    expect(find.text(WatchSensorNoticeCopy.healthAccessOff), findsNothing);
  });

  test('S-33905 the Start screen sentence is the pinned copy', () {
    expect(WatchSensorNoticeCopy.healthAccessOff, _healthAccessOffSentence);
  });

  testWidgets('S-33905 the pinned sentence is on screen exactly once', (
    tester,
  ) async {
    final harness = _Harness(_Source(heart: WatchSensorPermission.denied));
    await _open(tester, harness);

    expect(find.text(_healthAccessOffSentence), findsOneWidget);
  });

  testWidgets(
    'S-33906 an activity-only refusal skips the calories, not the beat',
    (tester) async {
      final harness = _Harness(
        _Source(
          heart: WatchSensorPermission.granted,
          activity: WatchSensorPermission.denied,
        ),
      );
      await _open(tester, harness);
      expect(find.byKey(WatchStartScreen.healthAccessKey), findsNothing);

      await harness.startSession();
      await harness.poke(tester);

      expect(harness.source.heartListening, isTrue);
      expect(harness.source.energyListening, isFalse);
    },
  );

  test(
    'S-33907 the real source remembers a refusal and not an unavailable',
    () async {
      var answer = 'denied';
      final calls = <String>[];
      _messenger.setMockMethodCallHandler(_sensorMethods, (call) async {
        calls.add(call.method);
        return answer;
      });

      final refused = WearSensorSource(methods: _sensorMethods);
      expect(await refused.heartRatePermission(), WatchSensorPermission.denied);
      expect(await refused.heartRatePermission(), WatchSensorPermission.denied);
      expect(
        calls.where((name) => name == 'heartRatePermission'),
        hasLength(1),
      );

      final fresh = WearSensorSource(methods: _sensorMethods);
      answer = 'granted';
      expect(await fresh.heartRatePermission(), WatchSensorPermission.granted);
      expect(
        calls.where((name) => name == 'heartRatePermission'),
        hasLength(2),
      );

      final asked = WearSensorSource(methods: _sensorMethods);
      answer = 'unavailable';
      expect(
        await asked.heartRatePermission(),
        WatchSensorPermission.unavailable,
      );
      answer = 'granted';
      expect(await asked.heartRatePermission(), WatchSensorPermission.granted);
      expect(
        calls.where((name) => name == 'heartRatePermission'),
        hasLength(4),
      );
    },
  );

  testWidgets(
    'S-33908 a launch restoring an active session asks nothing of its own',
    (tester) async {
      final harness = _Harness(_Source());
      await harness.startSession();

      await _open(tester, harness);

      expect(harness.source.heartCalls, 1);
    },
  );

  testWidgets(
    'S-33909 a heart-rate question that never answers leaves the launch standing',
    (tester) async {
      final harness = _Harness(_Source(heartNever: true));
      await _open(tester, harness);

      expect(find.byType(WatchStartScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('S-33909 a source that throws leaves the launch standing', (
    tester,
  ) async {
    final harness = _Harness(_Source(heartThrows: true));
    await _open(tester, harness);

    expect(find.byType(WatchStartScreen), findsOneWidget);
    expect(find.byKey(WatchStartScreen.healthAccessKey), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('S-33913 a late refusal draws the Health line by itself', (
    tester,
  ) async {
    final gate = Completer<WatchSensorPermission>();
    final harness = _Harness(_Source(heartGate: gate));
    await _open(tester, harness);
    expect(find.byKey(WatchStartScreen.healthAccessKey), findsNothing);

    gate.complete(WatchSensorPermission.denied);
    await _pumpSome(tester);

    expect(find.byKey(WatchStartScreen.healthAccessKey), findsOneWidget);
  });

  testWidgets(
    'S-33914 an up-front question that throws leaves the app standing',
    (tester) async {
      final harness = _Harness(_Source(), askThrows: true);
      await _open(tester, harness);

      expect(find.byType(WatchStartScreen), findsOneWidget);
      expect(find.byKey(WatchStartScreen.healthAccessKey), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'S-33910 the launch wiring asks the questions before the transport starts',
    () {
      final text = File(
        'lib/watch/app/wear_app.dart',
      ).readAsStringSync().replaceAll(RegExp(r'\s+'), ' ');

      final bootStart = text.indexOf('Future<void> _boot()');
      final bootEnd = text.indexOf('Future<void> _pruneAtLaunch(');
      expect(bootStart, greaterThan(-1));
      expect(bootEnd, greaterThan(bootStart));
      final boot = text.substring(bootStart, bootEnd);
      expect(boot, contains('unawaited(_askHealthAccess());'));
      expect(
        boot.indexOf('unawaited(_askHealthAccess());'),
        lessThan(boot.indexOf('await widget.transport.start();')),
      );

      final askStart = text.indexOf('Future<void> _askHealthAccess()');
      final askEnd = text.indexOf('Future<void> _onFrame(');
      expect(askStart, greaterThan(-1));
      expect(askEnd, greaterThan(askStart));
      final ask = text.substring(askStart, askEnd);
      expect(
        ask,
        contains(
          'if (widget.engine.session?.status == WatchSessionStatus.active) return;',
        ),
      );
      expect(ask, contains('await sensors.askHealthAccess();'));

      expect(
        text,
        contains('healthAccessOff: widget.sensors?.healthAccessOff ?? false,'),
      );
    },
  );

  test(
    'S-33911 the recorder keeps the heart-rate answer and still asks activity',
    () async {
      final denied = _Source(heart: WatchSensorPermission.denied);
      final recorder = WatchSensorRecorder(
        engine: WatchSessionEngine(InMemoryWatchSessionStore()),
        source: denied,
      );
      await recorder.askHealthAccess();
      expect(denied.prompts, ['heartRate', 'activity']);
      expect(recorder.heartRateAccess, WatchSensorPermission.denied);

      final energyDown = _Source(activityThrows: true);
      final energyRecorder = WatchSensorRecorder(
        engine: WatchSessionEngine(InMemoryWatchSessionStore()),
        source: energyDown,
      );
      await energyRecorder.askHealthAccess();
      expect(energyRecorder.heartRateAccess, WatchSensorPermission.granted);

      final heartDown = _Source(heartThrows: true);
      final heartRecorder = WatchSensorRecorder(
        engine: WatchSessionEngine(InMemoryWatchSessionStore()),
        source: heartDown,
      );
      await heartRecorder.askHealthAccess();
      expect(heartRecorder.heartRateAccess, WatchSensorPermission.unavailable);
      expect(heartDown.activityCalls, 1);
    },
  );

  testWidgets('S-33912 the Health line is reachable in both layouts', (
    tester,
  ) async {
    final harness = _Harness(_Source(heart: WatchSensorPermission.denied));
    await _open(tester, harness);

    await tester.scrollUntilVisible(
      find.byKey(WatchStartScreen.healthAccessKey),
      100,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(WatchStartScreen.healthAccessKey), findsOneWidget);

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(192, 192);
    addTearDown(tester.view.reset);
    await _pumpSome(tester);

    await tester.scrollUntilVisible(
      find.byKey(WatchStartScreen.healthAccessKey),
      100,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(WatchStartScreen.healthAccessKey), findsOneWidget);
  });
}
