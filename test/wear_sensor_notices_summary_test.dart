// The summary screen's note line and the shell wiring behind it (plan 319,
// D-31907; scenarios S-31912 and S-31913).
//
// Scenario mapping:
//   S-31912  the screen with a note at 800x600, 227 and 192, and without one
//   S-31913  the shell's closures: a refused heart rate, a stored beat, a
//            workout that did not start — on the summary and in the header
//
// Mock-first: an in-memory store, a fake link and never a real
// `Future.delayed` inside `testWidgets` (FakeAsync would hang on it). The shell
// owns a 1 s periodic timer, so `pumpAndSettle` is never used; every wait is an
// explicit `pump`. The harness is composed from
// `test/wear_workout_summary_screen_test.dart` and
// `test/wear_sensors_shell_test.dart` — copied, not imported.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain_watch_link/omnitrain_watch_link.dart';

import 'package:omnitrain/watch/app/wear_app.dart';
import 'package:omnitrain/watch/app/wear_watch_transport.dart';
import 'package:omnitrain/watch/logging/watch_menu_state.dart';
import 'package:omnitrain/watch/logging/watch_workout_summary.dart';
import 'package:omnitrain/watch/logging/watch_workout_summary_screen.dart';
import 'package:omnitrain/watch/nutrition/watch_nutrition_state.dart';
import 'package:omnitrain/watch/sensors/watch_platform_workout.dart';
import 'package:omnitrain/watch/sensors/watch_sensor_notice_copy.dart';
import 'package:omnitrain/watch/sensors/watch_sensor_recording.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_records.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/start/watch_phone_preferences.dart';
import 'package:omnitrain/watch/start/watch_session_start_paths.dart';
import 'package:omnitrain/watch/start/watch_sync_orchestrator.dart';

const MethodChannel _methods = MethodChannel('omnitrain/watch_link/methods');
const EventChannel _events = EventChannel('omnitrain/watch_link/events');

TestDefaultBinaryMessenger get _messenger =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

final DateTime _entryClock = DateTime.utc(2026, 11, 22, 9);

WatchWorkoutSummary _summary({
  int efforts = 12,
  bool allSets = true,
  int? bpm = 128,
  int seconds = 754,
}) => WatchWorkoutSummary(
  sessionId: 's-1',
  startedAt: _entryClock,
  endedAt: _entryClock.add(Duration(seconds: seconds)),
  effortCount: efforts,
  allSets: allSets,
  averageBpm: bpm,
);

Widget _screen(WatchWorkoutSummary summary, VoidCallback onDone, {String? note}) =>
    MaterialApp(
      theme: ThemeData(useMaterial3: true, brightness: Brightness.dark),
      home: WatchWorkoutSummaryScreen(
        summary: summary,
        onDone: onDone,
        note: note,
      ),
    );

/// A source the test drives by hand: one controller per `heartRate()` call, so
/// each listener's life is visible.
class _FakeSensors implements WatchSensorSource {
  _FakeSensors({this.heart = WatchSensorPermission.granted});

  final WatchSensorPermission heart;

  /// Never given in these tests, so it reads as the platform's own default;
  /// named to stay clear of the interface's `location()` method.
  final WatchSensorPermission locationAccess = WatchSensorPermission.unavailable;
  final List<StreamController<double>> controllers = [];
  int permissionAsks = 0;

  bool get listening => controllers.isNotEmpty && controllers.last.hasListener;

  @override
  Future<WatchSensorPermission> heartRatePermission() async {
    permissionAsks++;
    return heart;
  }

  @override
  Future<WatchSensorPermission> locationPermission() async => locationAccess;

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

/// A platform workout that opens nothing, so the tests stay off channels, and
/// that can report its `begin` as failed (plan 319, D-31902).
class _WorkoutStore implements WatchPlatformWorkoutStore, WatchWorkoutOutcomeSource {
  _WorkoutStore({this.fail = false});

  final bool fail;

  @override
  bool get lastBeginFailed => fail;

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
    preferences = WatchPhonePreferences(store: store);
    orchestrator = WatchSyncOrchestrator(
      transport: transport,
      paths: paths,
      engine: engine,
      nutrition: nutrition,
      preferences: preferences,
    );
    sensors = WatchSessionSensors(
      platform: WatchPlatformWorkout(store: workout ?? _WorkoutStore()),
      recorder: WatchSensorRecorder(engine: engine, source: source),
    );
  }

  final _FakeSensors source;
  final InMemoryWatchSessionStore store;
  final WearWatchTransport transport;
  late final WatchSessionEngine engine;
  late final WatchSessionStartPaths paths;
  late final WatchNutritionState nutrition;
  late final WatchPhonePreferences preferences;
  late final WatchSyncOrchestrator orchestrator;
  late final WatchSessionSensors sensors;

  Widget app() => WearApp(
    engine: engine,
    paths: paths,
    nutrition: nutrition,
    orchestrator: orchestrator,
    transport: transport,
    preferences: preferences,
    sensors: sensors,
  );

  Future<void> session({bool withSet = true}) async {
    await engine.createSession(
      modality: 'resistance_lifting',
      exercises: [
        {
          'sessionExerciseId': 'sx-set',
          'exerciseId': 'ex-set',
          'name': 'Slot set',
          'capabilities': ['reps', 'sets', 'load'],
        },
      ],
    );
    if (withSet) {
      await engine.appendObservation({
        'entryId': 'entry-summary-1',
        'eventId': 'entry-summary-1',
        'kind': WatchObservationKind.set,
        'loggedAt': utcIso(_entryClock),
        'sessionExerciseId': 'sx-set',
        'exerciseId': 'ex-set',
        'reps': 8,
        'loadKg': 40,
      });
    }
  }
}

Future<void> _open(WidgetTester tester, _Harness harness) async {
  await tester.pumpWidget(harness.app());
  for (var i = 0; i < 8; i++) {
    await tester.pump();
  }
}

/// Lets the shell's sensor lane finish its start (or stop).
Future<void> _pumpLane(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// The menu's End, through its Finish question, as the rating test drives it.
Future<void> _endFromMenu(WidgetTester tester) async {
  await tester.tap(find.text(WearApp.menuLabel));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.tap(find.text(WatchMenuCopy.finishLabel));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.scrollUntilVisible(
    find.text(WatchMenuCopy.confirmFinish),
    100,
    scrollable: find.ancestor(
      of: find.text(WatchMenuCopy.confirmTitle),
      matching: find.byType(Scrollable),
    ),
  );
  await tester.pump();
  await tester.tap(find.text(WatchMenuCopy.confirmFinish));
  await tester.pump();
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
  await tester.pump();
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

  for (final side in const [800.0, 227.0, 192.0]) {
    testWidgets('S-31912 ${side.round()} the note sits under the rows and above Done', (
      tester,
    ) async {
      if (side == 800) {
        _setView(tester, 800, 600);
      } else {
        _setView(tester, side, side);
      }
      await tester.pumpWidget(
        _screen(
          _summary(bpm: null),
          () {},
          note: WatchSensorNoticeCopy.noHeartRate,
        ),
      );

      expect(tester.takeException(), isNull, reason: 'no overflow');
      expect(find.byKey(WatchWorkoutSummaryScreen.noteKey), findsOneWidget);
      expect(find.text(WatchSensorNoticeCopy.noHeartRate), findsOneWidget);

      final setsRect = tester.getRect(find.text('Sets'));
      final noteRect = tester.getRect(find.byKey(WatchWorkoutSummaryScreen.noteKey));
      expect(noteRect.top, greaterThanOrEqualTo(setsRect.bottom));

      // At 800 everything is on screen without scrolling; the smaller sides
      // scroll Done into view first, which can take the note off-screen, so
      // the note-to-Done order is then checked only when both are laid out.
      if (side == 800) {
        final doneRect = tester.getRect(
          find.byKey(WatchWorkoutSummaryScreen.doneKey),
        );
        expect(doneRect.top, greaterThanOrEqualTo(noteRect.bottom));
      } else {
        await tester.ensureVisible(find.byKey(WatchWorkoutSummaryScreen.doneKey));
        await tester.pump();
        final doneRect = tester.getRect(
          find.byKey(WatchWorkoutSummaryScreen.doneKey),
        );
        final noteAfter = find.byKey(WatchWorkoutSummaryScreen.noteKey);
        if (tester.any(noteAfter)) {
          expect(
            doneRect.top,
            greaterThanOrEqualTo(tester.getRect(noteAfter).bottom),
          );
        }
        final size = tester.view.physicalSize / tester.view.devicePixelRatio;
        expect(doneRect.top, greaterThanOrEqualTo(0));
        expect(doneRect.left, greaterThanOrEqualTo(0));
        expect(doneRect.right, lessThanOrEqualTo(size.width),
            reason: 'Done is inside the view after scrolling');
        expect(doneRect.bottom, lessThanOrEqualTo(size.height),
            reason: 'Done is inside the view after scrolling');
      }
    });

    testWidgets('S-31912 ${side.round()} no note, no line', (tester) async {
      if (side == 800) {
        _setView(tester, 800, 600);
      } else {
        _setView(tester, side, side);
      }
      await tester.pumpWidget(_screen(_summary(bpm: null), () {}));

      expect(find.byKey(WatchWorkoutSummaryScreen.noteKey), findsNothing);
      expect(find.textContaining('permission'), findsNothing);
      expect(find.byKey(WatchWorkoutSummaryScreen.doneKey), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('S-31913 heart rate refused: the summary says so', (tester) async {
    _setView(tester, 227, 227);
    final harness = _Harness(
      _FakeSensors(heart: WatchSensorPermission.denied),
      workout: _WorkoutStore(),
    );
    await harness.session();
    await _open(tester, harness);
    await _pumpLane(tester);

    await _endFromMenu(tester);

    expect(find.text('Workout done'), findsOneWidget);
    expect(find.text(WatchSensorNoticeCopy.noHeartRate), findsOneWidget);
    expect(find.textContaining('Avg HR'), findsNothing);
  });

  testWidgets('S-31913 heart rate granted with a beat: Avg HR and no note', (
    tester,
  ) async {
    _setView(tester, 227, 227);
    final harness = _Harness(_FakeSensors(), workout: _WorkoutStore());
    await harness.session();
    await _open(tester, harness);
    await _pumpLane(tester);
    expect(harness.source.controllers, isNotEmpty, reason: 'the premise');
    harness.source.controllers.last.add(91);
    await _pumpLane(tester);

    await _endFromMenu(tester);

    expect(find.textContaining('Avg HR'), findsOneWidget);
    expect(find.byKey(WatchWorkoutSummaryScreen.noteKey), findsNothing);
  });

  testWidgets('S-31913 granted, no beat, the workout failed to start', (
    tester,
  ) async {
    _setView(tester, 227, 227);
    final harness = _Harness(
      _FakeSensors(),
      workout: _WorkoutStore(fail: true),
    );
    await harness.session();
    await _open(tester, harness);
    await _pumpLane(tester);

    await _endFromMenu(tester);

    expect(find.text('Workout done'), findsOneWidget);
    expect(find.text(WatchSensorNoticeCopy.noHeartRateNoWorkout), findsOneWidget);
  });

  testWidgets('S-31913 granted, no beat, workout fine: nothing to say', (
    tester,
  ) async {
    _setView(tester, 227, 227);
    final harness = _Harness(_FakeSensors(), workout: _WorkoutStore());
    await harness.session();
    await _open(tester, harness);
    await _pumpLane(tester);

    await _endFromMenu(tester);

    expect(find.text('Workout done'), findsOneWidget);
    expect(find.byKey(WatchWorkoutSummaryScreen.noteKey), findsNothing);
    expect(find.textContaining('Avg HR'), findsNothing);
  });

  testWidgets('S-31913 the running header says the workout did not start', (
    tester,
  ) async {
    _setView(tester, 227, 227);
    final harness = _Harness(
      _FakeSensors(),
      workout: _WorkoutStore(fail: true),
    );
    await harness.session();
    await _open(tester, harness);
    await _pumpLane(tester);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();

    expect(find.text(WatchSensorNoticeCopy.noWorkout), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('S-31913 a working workout has no header line', (tester) async {
    _setView(tester, 227, 227);
    final harness = _Harness(_FakeSensors(), workout: _WorkoutStore());
    await harness.session();
    await _open(tester, harness);
    await _pumpLane(tester);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();

    expect(find.text(WatchSensorNoticeCopy.noWorkout), findsNothing);
  });

  testWidgets('S-31913 a refused heart rate is not a header line', (tester) async {
    _setView(tester, 227, 227);
    final harness = _Harness(
      _FakeSensors(heart: WatchSensorPermission.denied),
      workout: _WorkoutStore(),
    );
    await harness.session();
    await _open(tester, harness);
    await _pumpLane(tester);

    expect(find.textContaining('permission'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
