// The Wear logging screen draws the sensor notices — why a sensor is silent —
// as header lines under the status line (plan 319, unit 319b part 2).
//
// Plan: `docs/plans/2026-11-24-319-wear-sensor-notices-plan/
// 2026-11-24-319-wear-sensor-notices-plan.md`
//   S-31911 the header at 800x600, 227x227 and 192x192: the distance line
//           `No distance, location permission is off` while location is
//           refused, both lines in the order workout then distance when the
//           workout also failed to start (roomy), only `Workout didn't start`
//           on the compact layouts, the workout line alone with no recorder at
//           all, nothing without a cause, and no line on a lift even with the
//           location refused; no exception, everything inside the view, the
//           name above the line, the Log button inside the view.
//
// Plain `testWidgets`; never a real `Future.delayed`; the screen owns a 1 s
// ticker, so `pumpAndSettle` is never used — every wait is an explicit `pump`,
// and the tree is replaced with a `SizedBox` at the end so the ticker cannot
// outlive a test. The fixture clock is fixed, so no real-clock thresholds.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omnitrain/watch/logging/watch_logging_screen.dart';
import 'package:omnitrain/watch/logging/watch_logging_state.dart';
import 'package:omnitrain/watch/sensors/watch_sensor_recording.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';

// The literal words, not `WatchSensorNoticeCopy`: the test pins the copy.
const String _noDistance = 'No distance, location permission is off';
const String _noWorkout = "Workout didn't start";

/// The sensor hardware the recorder is built over: heart rate is absent and
/// nothing streams, so the only thing that matters is the location answer the
/// test sets.
class _Source implements WatchSensorSource {
  _Source(this.locationAnswer);

  // `location` itself would clash with the interface's `location()` stream.
  final WatchSensorPermission locationAnswer;

  @override
  Future<WatchSensorPermission> heartRatePermission() async =>
      WatchSensorPermission.unavailable;

  @override
  Future<WatchSensorPermission> locationPermission() async => locationAnswer;

  @override
  Stream<double> heartRate() => const Stream<double>.empty();

  @override
  Stream<WatchLocationFix> location() => const Stream<WatchLocationFix>.empty();
}

/// Deterministic clock: nothing on screen is asserted against
/// `DateTime.now()`.
class _Clock {
  _Clock(this.now);

  DateTime now;

  DateTime call() => now;
}

/// Pumps the logging screen over a one-exercise cardio session (`Run Alpha` by
/// default). With `locationDenied` a recorder is built over the source and
/// started, so it asks location for the run and remembers `denied`; with
/// `workoutFailed` the shell's workout question answers yes. No recorder is
/// built for the workout-only case: the closure alone must be enough.
Future<void> _pump(
  WidgetTester tester, {
  required double side,
  List<String> capabilities = const ['distance', 'time'],
  bool locationDenied = false,
  bool workoutFailed = false,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = Size(side, side);
  addTearDown(tester.view.reset);

  final clock = _Clock(DateTime.utc(2026, 11, 24, 10));
  final engine = WatchSessionEngine(
    InMemoryWatchSessionStore(),
    clock: clock.call,
  );
  final session = await engine.createSession(
    modality: 'cardio_endurance',
    exercises: <Map<String, Object?>>[
      <String, Object?>{
        'sessionExerciseId': 'sx-r',
        'exerciseId': 'ex-r',
        'name': 'Run Alpha',
        'capabilities': capabilities,
      },
    ],
  );
  WatchSensorRecorder? recorder;
  if (locationDenied) {
    recorder = WatchSensorRecorder(
      engine: engine,
      source: _Source(WatchSensorPermission.denied),
    );
    await recorder.start(session);
  }
  final state = WatchLoggingState(
    engine: engine,
    clock: clock.call,
    sensors: recorder,
    workoutNotice: () => workoutFailed,
  );
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(useMaterial3: true, brightness: Brightness.dark),
      home: WatchLoggingScreen(state: state),
    ),
  );
  await tester.pump();
}

/// The primary button: the slot is a run, so before its clock starts it reads
/// Start (plan 330b); the guard is where it sits, not what it says.
Finder _logButton() => find.widgetWithText(FilledButton, 'Start');

void main() {
  for (final side in const [800.0, 227.0, 192.0]) {
    testWidgets('S-31911 ${side.round()} the distance line shows while '
        'location is refused', (tester) async {
      await _pump(tester, side: side, locationDenied: true);

      final line = find.text(_noDistance);
      expect(line, findsOneWidget);
      final rect = tester.getRect(line);
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(side));
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(
        tester.getRect(find.text('Run Alpha')).bottom,
        lessThanOrEqualTo(rect.top),
        reason: 'the name sits above the notice line',
      );
      expect(_logButton(), findsOneWidget);
      final log = tester.getRect(_logButton());
      expect(log.bottom, lessThanOrEqualTo(side));
      expect(log.left, greaterThanOrEqualTo(0));
      expect(log.right, lessThanOrEqualTo(side));
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('S-31911 ${side.round()} both causes: the roomy layout draws '
        'both, a round one only the first', (tester) async {
      await _pump(tester, side: side, locationDenied: true, workoutFailed: true);

      final workout = find.text(_noWorkout);
      final distance = find.text(_noDistance);
      if (side >= 260) {
        expect(workout, findsOneWidget);
        expect(distance, findsOneWidget);
        // The workout failure is the more serious cause: first.
        expect(
          tester.getRect(workout).top,
          lessThan(tester.getRect(distance).top),
        );
      } else {
        expect(workout, findsOneWidget);
        expect(distance, findsNothing);
      }
      expect(_logButton(), findsOneWidget);
      final log = tester.getRect(_logButton());
      expect(log.bottom, lessThanOrEqualTo(side));
      expect(log.left, greaterThanOrEqualTo(0));
      expect(log.right, lessThanOrEqualTo(side));
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('S-31911 ${side.round()} the workout line alone', (
      tester,
    ) async {
      await _pump(tester, side: side, workoutFailed: true);

      final workout = find.text(_noWorkout);
      expect(workout, findsOneWidget);
      expect(find.text(_noDistance), findsNothing);
      final rect = tester.getRect(workout);
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(side));
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('S-31911 ${side.round()} no cause, no line', (tester) async {
      await _pump(tester, side: side);

      expect(find.text(_noDistance), findsNothing);
      expect(find.text(_noWorkout), findsNothing);
      expect(find.textContaining('permission'), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
    'S-31911 800 a refused location on a lift draws nothing',
    (tester) async {
      await _pump(
        tester,
        side: 800,
        capabilities: const ['reps', 'sets', 'load'],
        locationDenied: true,
      );

      // The recorder never asks location for a lift, so no answer is ever
      // remembered: the line follows the exercise, not the source.
      expect(find.text(_noDistance), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
    },
  );
}
