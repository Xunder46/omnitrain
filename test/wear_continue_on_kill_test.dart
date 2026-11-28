// Continuing a Wear workout the killed process left running (plan 331).
//
// Plan: `docs/plans/2026-11-27-331-wear-continue-on-kill-plan/
//   2026-11-27-331-wear-continue-on-kill-plan.md`
//   S-33101 an active stored session adopts the stranded exercise (a platform,
//           b sensors, c the native channel, d the shell)
//   S-33102 a store that cannot continue ends the stranded exercise
//   S-33103 completed, abandoned and absent stored sessions never adopt
//   S-33104 recovery runs once per open workout
//   S-33105 the adoption is consumed once and tied to its session
//   S-33106 the Kotlin adopt path, guarded as text
//   S-33107 peekStoredSession reads without restoring
//   S-33108 the shell asks before it restores
//
// Mock-first: an in-memory store, a fake source and mocked channels; no real
// `Future.delayed` inside `testWidgets` (FakeAsync would hang on it). The shell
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
import 'package:omnitrain/watch/sensors/watch_sensor_recording.dart';
import 'package:omnitrain/watch/sensors/wear_sensor_source.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_records.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/start/watch_session_start_paths.dart';
import 'package:omnitrain/watch/start/watch_sync_orchestrator.dart';

/// The start instant the scenarios use, unlike every default in the suites.
final DateTime _startInstant = DateTime.utc(2026, 11, 3, 7, 41, 9);

const String _kt = 'android/app/src/wear/kotlin/dev/sasha/omnitrain';

String _read(String path) =>
    File(path).readAsStringSync().replaceAll('\r\n', '\n');

/// Whitespace-collapsed text, so a statement may be compared across the line
/// breaks the Kotlin and Dart sources wrap it in.
String _collapse(String source) => source.replaceAll(RegExp(r'\s+'), ' ');

String _body(String source, String signature) {
  final start = source.indexOf(signature);
  expect(start, greaterThan(0), reason: '$signature is missing');
  final rest = source.substring(start + signature.length);
  final next = RegExp(
    r'\n    (/\*\*|// MARK|private fun |override fun |fun |init )',
  ).firstMatch(rest);
  return source.substring(
    start,
    next == null ? source.length : start + signature.length + next.start,
  );
}

/// A session row built directly, for the scenarios that name their own session.
WatchSessionRecord _session(
  String id, {
  String status = WatchSessionStatus.active,
  String? modality = 'cardio_endurance',
}) => WatchSessionRecord(
  recordId: 'row-$id',
  sessionId: id,
  recordedAt: _startInstant,
  startedAt: _startInstant,
  modality: modality,
  source: 'watch',
  status: status,
  currentExerciseIndex: 0,
);

/// Deterministic clock. Timestamps are asserted against this, never against
/// `DateTime.now()`.
class _Clock {
  _Clock(this.now);

  DateTime now;

  DateTime call() => now;

  void advance(Duration delta) => now = now.add(delta);
}

/// The health store, as the watch sees it: sessions it started, and whatever a
/// previous process left in progress.
class _FakePlatformStore implements WatchPlatformWorkoutStore {
  final List<String> begun = [];
  final List<String> ended = [];

  /// What the health store reports as still running — the shape a kill leaves
  /// behind.
  final List<String> inProgress = [];

  @override
  Future<void> begin(String activityType) async {
    begun.add(activityType);
    inProgress.add(activityType);
  }

  @override
  Future<void> end() async {
    if (inProgress.isNotEmpty) ended.add(inProgress.removeAt(0));
  }

  @override
  Future<List<String>> inProgressActivityTypes() async =>
      List.unmodifiable(inProgress);
}

/// A store that can continue: asked by the recovery, answers [continues], and
/// never ends or begins anything itself.
class _ContinuingStore extends _FakePlatformStore
    implements WatchWorkoutContinuation {
  _ContinuingStore({this.continues = false, this.throws = false});

  bool continues;
  bool throws;
  int continueCalls = 0;
  String? lastActivityType;
  DateTime? lastStartedAt;

  @override
  Future<bool> continueInProgress(
    String activityType, {
    required DateTime startedAt,
  }) async {
    continueCalls++;
    lastActivityType = activityType;
    lastStartedAt = startedAt;
    if (throws) throw PlatformException(code: 'adopt-failed');
    return continues;
  }
}

/// The sensor hardware the plain tests drive: a counted heart-rate
/// subscription is the "the sensors started" observation.
class _FakeSensorSource implements WatchSensorSource {
  int heartRateSubscriptions = 0;

  final _beats = StreamController<double>.broadcast();

  @override
  Future<WatchSensorPermission> heartRatePermission() async =>
      WatchSensorPermission.granted;

  @override
  Future<WatchSensorPermission> locationPermission() async =>
      WatchSensorPermission.unavailable;

  @override
  Stream<double> heartRate() {
    heartRateSubscriptions++;
    return _beats.stream;
  }

  @override
  Stream<WatchLocationFix> location() => const Stream.empty();

  Future<void> close() async {
    await _beats.close();
  }
}

/// A source the Wear store can ask its permissions from, for the channel tests.
class _GrantedSource implements WatchSensorSource {
  @override
  Future<WatchSensorPermission> heartRatePermission() async =>
      WatchSensorPermission.granted;

  @override
  Future<WatchSensorPermission> locationPermission() async =>
      WatchSensorPermission.unavailable;

  @override
  Stream<double> heartRate() => const Stream.empty();

  @override
  Stream<WatchLocationFix> location() => const Stream.empty();
}

const MethodChannel _linkMethods = MethodChannel('omnitrain/watch_link/methods');
const EventChannel _linkEvents = EventChannel('omnitrain/watch_link/events');

TestDefaultBinaryMessenger get _messenger =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

/// A source the shell test drives by hand: one controller per `heartRate()`
/// call, so each listener's life is visible.
class _FakeSensors implements WatchSensorSource {
  final List<StreamController<double>> controllers = [];
  int permissionAsks = 0;

  bool get listening => controllers.isNotEmpty && controllers.last.hasListener;

  @override
  Future<WatchSensorPermission> heartRatePermission() async {
    permissionAsks++;
    return WatchSensorPermission.granted;
  }

  @override
  Future<WatchSensorPermission> locationPermission() async =>
      WatchSensorPermission.unavailable;

  @override
  Stream<double> heartRate() {
    final controller = StreamController<double>(
      onCancel: () => Future<void>.value(),
    );
    controllers.add(controller);
    return controller.stream;
  }

  @override
  Stream<WatchLocationFix> location() => const Stream.empty();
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
    _messenger.setMockMethodCallHandler(_linkMethods, (call) async {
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
      _linkEvents,
      MockStreamHandler.inline(onListen: (arguments, events) {}),
    );
  });

  tearDown(() {
    _messenger.setMockMethodCallHandler(_linkMethods, null);
    _messenger.setMockStreamHandler(_linkEvents, null);
  });

  group('S-33101 an active stored session adopts the stranded exercise', () {
    test('S-33101a the platform holds the workout for its session', () async {
      final continuing =
          _ContinuingStore(continues: true)..inProgress.addAll(['running']);
      final platform = WatchPlatformWorkout(store: continuing);
      final session = _session('s-331a');
      final type = WatchActivityTypes.forSession(session)!;

      expect(
        await platform.recoverInProgress(
          storedSession: () async => session,
        ),
        isEmpty,
      );
      expect(continuing.ended, isEmpty);
      expect(continuing.begun, isEmpty);
      expect(continuing.continueCalls, 1);
      expect(continuing.lastActivityType, type.watchOs);
      expect(continuing.lastStartedAt, session.startedAt);
      expect(platform.running, type);

      expect(await platform.start(session), type);
      expect(continuing.begun, isEmpty);
      expect(continuing.ended, isEmpty);
    });

    test('S-33101b the session sensors adopt without a second exercise',
        () async {
      final clock = _Clock(_startInstant);
      final source = _FakeSensorSource();
      addTearDown(source.close);
      final store = InMemoryWatchSessionStore();
      final engine = WatchSessionEngine(store, clock: clock.call);
      final session = await engine.createSession(modality: 'cardio_endurance');
      clock.advance(const Duration(minutes: 1));
      final continuing =
          _ContinuingStore(continues: true)..inProgress.addAll(['running']);
      final sensors = WatchSessionSensors(
        platform: WatchPlatformWorkout(store: continuing),
        recorder: WatchSensorRecorder(
          engine: engine,
          source: source,
          clock: clock.call,
        ),
      );
      addTearDown(sensors.stop);

      expect(
        await sensors.recoverInProgress(storedSession: () async => session),
        isEmpty,
      );
      expect(continuing.ended, isEmpty);
      expect(continuing.begun, isEmpty);

      await sensors.start(session);

      expect(continuing.begun, isEmpty);
      expect(continuing.ended, isEmpty);
      expect(source.heartRateSubscriptions, 1);
    });

    testWidgets('S-33101d the shell adopts the workout at launch', (
      tester,
    ) async {
      final continuing =
          _ContinuingStore(continues: true)..inProgress.addAll(['running']);
      final harness = _Harness(_FakeSensors(), workout: continuing);
      await harness.store.append(_session('s-331a'));

      await _open(tester, harness);

      expect(continuing.ended, isEmpty);
      expect(continuing.begun, isEmpty);
      expect(harness.source.listening, isTrue);
    });
  });

  group('S-33101c the Wear store asks the native half to adopt', () {
    test('S-33101c an adoption answered true is sent as adopt', () async {
      final methods = MethodChannel(WearPlatformWorkoutStore.methodsName);
      final calls = <MethodCall>[];
      _messenger.setMockMethodCallHandler(methods, (call) async {
        calls.add(call);
        return true;
      });
      addTearDown(() => _messenger.setMockMethodCallHandler(methods, null));
      final store = WearPlatformWorkoutStore(
        source: _GrantedSource(),
        methods: methods,
      );

      expect(
        await store.continueInProgress('running', startedAt: _startInstant),
        isTrue,
      );
      expect(calls.single.method, 'adopt');
      final arguments = calls.single.arguments as Map;
      expect(arguments['activity'], 'exercise_type_running');
      expect(arguments['startedAtMillis'], _startInstant.millisecondsSinceEpoch);
    });

    test('S-33101c an adoption answered false reads as refused', () async {
      final methods = MethodChannel(WearPlatformWorkoutStore.methodsName);
      _messenger.setMockMethodCallHandler(methods, (call) async => false);
      addTearDown(() => _messenger.setMockMethodCallHandler(methods, null));
      final store = WearPlatformWorkoutStore(
        source: _GrantedSource(),
        methods: methods,
      );

      expect(
        await store.continueInProgress('running', startedAt: _startInstant),
        isFalse,
      );
    });

    test('S-33101c a null answer reads as refused', () async {
      final methods = MethodChannel(WearPlatformWorkoutStore.methodsName);
      _messenger.setMockMethodCallHandler(methods, (call) async => null);
      addTearDown(() => _messenger.setMockMethodCallHandler(methods, null));
      final store = WearPlatformWorkoutStore(
        source: _GrantedSource(),
        methods: methods,
      );

      expect(
        await store.continueInProgress('running', startedAt: _startInstant),
        isFalse,
      );
    });

    test('S-33101c a thrown platform error reads as refused', () async {
      final methods = MethodChannel(WearPlatformWorkoutStore.methodsName);
      _messenger.setMockMethodCallHandler(methods, (call) async {
        throw PlatformException(code: 'adopt-failed');
      });
      addTearDown(() => _messenger.setMockMethodCallHandler(methods, null));
      final store = WearPlatformWorkoutStore(
        source: _GrantedSource(),
        methods: methods,
      );

      expect(
        await store.continueInProgress('running', startedAt: _startInstant),
        isFalse,
      );
    });

    test('S-33101c a missing native half reads as refused', () async {
      final methods = MethodChannel(WearPlatformWorkoutStore.methodsName);
      _messenger.setMockMethodCallHandler(methods, null);
      final store = WearPlatformWorkoutStore(
        source: _GrantedSource(),
        methods: methods,
      );

      expect(
        await store.continueInProgress('running', startedAt: _startInstant),
        isFalse,
      );
    });
  });

  group('S-33102 a store that cannot continue ends the stranded exercise', () {
    test('S-33102 a refused adoption ends it and the session starts anew',
        () async {
      final continuing = _ContinuingStore(continues: false)
        ..inProgress.addAll(['running']);
      final platform = WatchPlatformWorkout(store: continuing);
      final session = _session('s-331a');

      expect(
        await platform.recoverInProgress(storedSession: () async => session),
        ['running'],
      );
      expect(continuing.ended, ['running']);
      expect(continuing.continueCalls, 1);
      expect(platform.running, isNull);

      await platform.start(session);

      expect(continuing.begun, ['running']);
    });

    test('S-33102 a store without the continuation ends it', () async {
      final health = _FakePlatformStore()..inProgress.addAll(['running']);
      final platform = WatchPlatformWorkout(store: health);
      final session = _session('s-331a');

      expect(
        await platform.recoverInProgress(storedSession: () async => session),
        ['running'],
      );
      expect(health.ended, ['running']);
      expect(platform.running, isNull);

      await platform.start(session);

      expect(health.begun, ['running']);
    });

    test('S-33109 a stored session that cannot be read ends it, not the launch',
        () async {
      // Review of plan 331: the stored-session read is new, and a throw there
      // must read as "no stored session", never abort the boot.
      final continuing = _ContinuingStore(continues: true)
        ..inProgress.addAll(['running']);
      final platform = WatchPlatformWorkout(store: continuing);

      final ended = await platform.recoverInProgress(
        storedSession: () async => throw StateError('the store is unreadable'),
      );

      expect(ended, ['running']);
      expect(continuing.ended, ['running']);
      expect(continuing.continueCalls, 0);
      expect(platform.running, isNull);
    });

    test('S-33102 a thrown adoption ends it without escaping', () async {
      final continuing = _ContinuingStore(continues: true, throws: true)
        ..inProgress.addAll(['running']);
      final platform = WatchPlatformWorkout(store: continuing);
      final session = _session('s-331a');

      expect(
        await platform.recoverInProgress(storedSession: () async => session),
        ['running'],
      );
      expect(continuing.ended, ['running']);
      expect(continuing.continueCalls, 1);
      expect(platform.running, isNull);
    });
  });

  group('S-33103 only an active stored session may adopt', () {
    test('S-33103 a completed stored session ends the stranded exercise',
        () async {
      final continuing =
          _ContinuingStore(continues: true)..inProgress.addAll(['running']);
      final platform = WatchPlatformWorkout(store: continuing);

      expect(
        await platform.recoverInProgress(
          storedSession: () async =>
              _session('s-331a', status: WatchSessionStatus.completed),
        ),
        ['running'],
      );
      expect(continuing.ended, ['running']);
      expect(continuing.continueCalls, 0);
      expect(platform.running, isNull);
    });

    test('S-33103 an abandoned stored session ends the stranded exercise',
        () async {
      final continuing =
          _ContinuingStore(continues: true)..inProgress.addAll(['running']);
      final platform = WatchPlatformWorkout(store: continuing);

      expect(
        await platform.recoverInProgress(
          storedSession: () async =>
              _session('s-331a', status: WatchSessionStatus.abandoned),
        ),
        ['running'],
      );
      expect(continuing.ended, ['running']);
      expect(continuing.continueCalls, 0);
      expect(platform.running, isNull);
    });

    test('S-33103 no stored session at all ends the stranded exercise',
        () async {
      final continuing =
          _ContinuingStore(continues: true)..inProgress.addAll(['running']);
      final platform = WatchPlatformWorkout(store: continuing);

      expect(
        await platform.recoverInProgress(storedSession: () async => null),
        ['running'],
      );
      expect(continuing.ended, ['running']);
      expect(continuing.continueCalls, 0);
      expect(platform.running, isNull);
      expect(continuing.inProgress, isEmpty);

      expect(await platform.recoverInProgress(), isEmpty);
      expect(continuing.continueCalls, 0);
    });
  });

  group('S-33104 recovery runs once per open workout', () {
    test('S-33104 a second recovery after an adoption changes nothing',
        () async {
      final continuing =
          _ContinuingStore(continues: true)..inProgress.addAll(['running']);
      final platform = WatchPlatformWorkout(store: continuing);
      final session = _session('s-331a');
      final type = WatchActivityTypes.forSession(session)!;

      expect(
        await platform.recoverInProgress(storedSession: () async => session),
        isEmpty,
      );
      expect(await platform.recoverInProgress(storedSession: () async => session), isEmpty);

      expect(continuing.continueCalls, 1);
      expect(continuing.ended, isEmpty);
      expect(platform.running, type);
    });

    test('S-33104 a recovery after a normal start asks nothing', () async {
      final continuing = _ContinuingStore(continues: true);
      final platform = WatchPlatformWorkout(store: continuing);
      final session = _session('s-331a');

      await platform.start(session);

      expect(await platform.recoverInProgress(), isEmpty);
      expect(continuing.continueCalls, 0);
      expect(continuing.ended, isEmpty);
    });
  });

  group('S-33105 the adoption is consumed once and tied to its session', () {
    test('S-33105a the session consumes the adoption, then ends it once',
        () async {
      final continuing =
          _ContinuingStore(continues: true)..inProgress.addAll(['running']);
      final platform = WatchPlatformWorkout(store: continuing);
      final session = _session('s-331a');

      await platform.recoverInProgress(storedSession: () async => session);
      await platform.start(session);
      await platform.end();

      expect(continuing.ended, ['running']);

      await platform.end();

      expect(continuing.ended, hasLength(1));

      await platform.start(session);

      expect(continuing.begun, ['running']);
    });

    test('S-33105d the adoption is used up by the first start', () async {
      // Lead addition after the mutation pass: a SECOND start for the same
      // session, with the first still open, is an ordinary start (it ends the
      // open workout and begins a new one) and never adopts again.
      final continuing =
          _ContinuingStore(continues: true)..inProgress.addAll(['running']);
      final platform = WatchPlatformWorkout(store: continuing);
      final session = _session('s-331a');

      await platform.recoverInProgress(storedSession: () async => session);
      await platform.start(session);
      expect(continuing.begun, isEmpty);

      await platform.start(session);

      expect(continuing.ended, hasLength(1));
      expect(continuing.begun, ['running']);
    });

    test('S-33103e nothing stranded asks nothing and adopts nothing', () async {
      // Lead addition after the mutation pass: a clean launch (the health
      // store reports no exercise) with an active stored session never reaches
      // the native call, whatever the store would answer.
      final continuing = _ContinuingStore(continues: true);
      final platform = WatchPlatformWorkout(store: continuing);

      final ended = await platform.recoverInProgress(
        storedSession: () async => _session('s-331a'),
      );

      expect(ended, isEmpty);
      expect(continuing.continueCalls, 0);
      expect(platform.running, isNull);
    });

    test('S-33105b another session ends the adopted one and begins its own',
        () async {
      final continuing =
          _ContinuingStore(continues: true)..inProgress.addAll(['running']);
      final platform = WatchPlatformWorkout(store: continuing);

      await platform.recoverInProgress(
        storedSession: () async => _session('s-331a'),
      );
      await platform.start(_session('s-331b'));

      expect(continuing.ended, hasLength(1));
      expect(continuing.begun, ['running']);
    });

    test('S-33105c an adopted workout ends without a start', () async {
      final continuing =
          _ContinuingStore(continues: true)..inProgress.addAll(['running']);
      final platform = WatchPlatformWorkout(store: continuing);

      await platform.recoverInProgress(
        storedSession: () async => _session('s-331a'),
      );
      await platform.end();

      expect(continuing.ended, hasLength(1));
      expect(platform.running, isNull);
    });
  });

  group('S-33106 the Kotlin adopt path', () {
    test('S-33106 the channel dispatches adopt with its arguments', () {
      final workout = _collapse(_read('$_kt/WearWorkout.kt'));
      expect(workout, contains(_collapse('"adopt" -> adopt(')));
      expect(workout, contains(_collapse('call.argument<String>("activity"),')));
      expect(
        workout,
        contains(_collapse('call.argument<Number>("startedAtMillis")?.toLong(),')),
      );
    });

    test('S-33106 the adopt body takes the exercise over without ending it',
        () {
      final body = _collapse(_body(_read('$_kt/WearWorkout.kt'), 'private fun adopt('));
      expect(body, contains(_collapse('ExerciseTrackedStatus.OWNED_EXERCISE_IN_PROGRESS')));
      expect(body, contains(_collapse('info.exerciseType == type')));
      expect(
        body,
        contains(
          _collapse('client().setUpdateCallback(activity.mainExecutor, callback)'),
        ),
      );
      expect(body, contains(_collapse('startService(startedAtMillis)')));
      expect(body, contains(_collapse('result.success(true)')));
      expect(body, isNot(contains('endExerciseAsync')));
      expect(body, isNot(contains('startExerciseAsync')));
      expect(body, isNot(contains('clearUpdates')));
    });

    test('S-33106 the adopt service carries the session start', () {
      final source = _read('$_kt/WearWorkout.kt');
      final body = _collapse(
        _body(source, 'private fun startService(startedAtMillis: Long? = null)'),
      );
      expect(body, contains(_collapse('putExtra(WorkoutService.EXTRA_STARTED_AT_MILLIS')));
    });

    test('S-33106 the service seeds the chip stopwatch from the real start',
        () {
      final service = _collapse(_read('$_kt/WorkoutService.kt'));
      expect(
        service,
        contains(_collapse('const val EXTRA_STARTED_AT_MILLIS = "startedAtMillis"')),
      );
      expect(
        service,
        contains(
          _collapse('intent?.getLongExtra(EXTRA_STARTED_AT_MILLIS, -1L) ?: -1L'),
        ),
      );
      expect(
        service,
        contains(
          _collapse('(System.currentTimeMillis() - startedAtMillis).coerceAtLeast(0L)'),
        ),
      );
      expect(
        service,
        contains(
          _collapse('val chipStart = SystemClock.elapsedRealtime() - elapsedMillis'),
        ),
      );
    });
  });

  group('S-33107 peekStoredSession reads without restoring', () {
    test('S-33107 an empty store reads nothing', () async {
      final engine = WatchSessionEngine(InMemoryWatchSessionStore());

      expect(await engine.peekStoredSession(), isNull);
    });

    test('S-33107 the newest row of a session is what it reads', () async {
      final clock = _Clock(_startInstant);
      final store = InMemoryWatchSessionStore();
      final engine = WatchSessionEngine(store, clock: clock.call);
      final session = await engine.createSession(modality: 'cardio_endurance');
      clock.advance(const Duration(minutes: 1));
      final finished = await engine.finishSession();

      final fresh = WatchSessionEngine(store, clock: clock.call);
      final peeked = await fresh.peekStoredSession();

      expect(peeked?.sessionId, session.sessionId);
      expect(peeked?.recordId, finished.recordId);
      expect(peeked?.status, WatchSessionStatus.completed);
    });

    test('S-33107 the peek restores nothing', () async {
      final clock = _Clock(_startInstant);
      final store = InMemoryWatchSessionStore();
      final engine = WatchSessionEngine(store, clock: clock.call);
      await engine.createSession(modality: 'cardio_endurance');
      clock.advance(const Duration(minutes: 1));
      await engine.finishSession();

      final fresh = WatchSessionEngine(store, clock: clock.call);
      await fresh.peekStoredSession();

      expect(fresh.session, isNull);
      expect(fresh.observations, isEmpty);
    });
  });

  group('S-33108 the shell asks before it restores', () {
    test('S-33108 the boot recovers the workout before the engine restores',
        () {
      final boot = _collapse(_read('lib/watch/app/wear_app.dart'));
      final recovery = _collapse(
        'await widget.sensors?.recoverInProgress('
        ' storedSession: widget.engine.peekStoredSession, );',
      );
      final restore = _collapse('await widget.engine.restore();');
      final recoveryAt = boot.indexOf(recovery);
      final restoreAt = boot.indexOf(restore);

      expect(recoveryAt, greaterThan(0));
      expect(restoreAt, greaterThan(0));
      expect(recoveryAt, lessThan(restoreAt));
    });
  });
}
