// The Wear logging screen draws the set caption in ONE status line with the
// sensor readings, in the header (plan 318, unit 318b).
//
// Plan: `docs/plans/2026-11-23-318-wear-planned-sets-plan/
// 2026-11-23-318-wear-planned-sets-plan.md`
//   S-31808 the header at 800x600, 227x227 and 192x192: `Set 2 of 3  ·  130 bpm`
//           with a heart-rate reading, `Set 2 of 3` alone without one, a hold
//           exercise shows no caption (the reading alone), a round shows the
//           countdown and the reading and no caption (a round has none); no
//           exception, the line inside the view, the name above it.
//
// Plain `testWidgets`; never a real `Future.delayed`; the screens own a 1 s
// ticker, so `pumpAndSettle` is never used — every wait is an explicit `pump`,
// and the tree is replaced with a `SizedBox` at the end so the ticker cannot
// outlive a test. The fixture clock is fixed, so no real-clock thresholds.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omnitrain/watch/logging/watch_logging_screen.dart';
import 'package:omnitrain/watch/logging/watch_logging_state.dart';
import 'package:omnitrain/watch/sensors/watch_sensor_recording.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_records.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';

/// Alpha Press's planned rows: three sets, so one logged set reads `Set 2 of 3`.
const List<Map<String, Object?>> _alphaRows = [
  {'reps': 8, 'loadKg': 40.0},
  {'reps': 6, 'loadKg': 42.5},
  {'reps': 5},
];

/// The sensor hardware the recorder is built over: nothing streams, so the
/// reading on screen is the one the test appends to the engine itself.
class _NoSensors implements WatchSensorSource {
  @override
  Future<WatchSensorPermission> heartRatePermission() async =>
      WatchSensorPermission.unavailable;

  @override
  Future<WatchSensorPermission> locationPermission() async =>
      WatchSensorPermission.unavailable;

  @override
  Stream<double> heartRate() => const Stream<double>.empty();

  @override
  Stream<WatchLocationFix> location() => const Stream<WatchLocationFix>.empty();
}

/// Deterministic clock: the countdown is asserted against this, never against
/// `DateTime.now()`.
class _Clock {
  _Clock(this.now);

  DateTime now;

  DateTime call() => now;
}

/// Every `Text` whose data starts `Set ` — the caption, and nothing else.
Finder _textsStartingSet() => find.byWidgetPredicate(
  (widget) =>
      widget is Text && widget.data != null && widget.data!.startsWith('Set '),
);

Future<WatchLoggingState> _pump(
  WidgetTester tester, {
  required double side,
  String effortKind = 'set',
  List<String> capabilities = const ['reps', 'sets', 'load'],
  List<Map<String, Object?>> plannedSets = const [],
  bool heartRate = false,
  bool logOneSet = false,
  bool roundCountdown = false,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = Size(side, side);
  addTearDown(tester.view.reset);

  final clock = _Clock(DateTime.utc(2026, 11, 23, 10));
  final engine = WatchSessionEngine(
    InMemoryWatchSessionStore(),
    clock: clock.call,
  );
  await engine.createSession(
    modality: 'resistance_lifting',
    exercises: <Map<String, Object?>>[
      <String, Object?>{
        'sessionExerciseId': 'sx-a',
        'exerciseId': 'ex-a',
        'name': 'Alpha Press',
        'capabilities': capabilities,
        'effortKind': effortKind,
        if (plannedSets.isNotEmpty) 'plannedSets': plannedSets,
      },
    ],
  );
  if (heartRate) {
    await engine.appendSensorSample(
      kind: WatchSensorKind.heartRate,
      value: 130,
    );
  }
  if (roundCountdown) {
    await engine.startTimer(WatchTimerKind.round, plannedDurationMs: 60000);
  }
  final state = WatchLoggingState(
    engine: engine,
    clock: clock.call,
    sensors: heartRate
        ? WatchSensorRecorder(engine: engine, source: _NoSensors())
        : null,
  );
  if (logOneSet) {
    await state.log();
  }
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(useMaterial3: true, brightness: Brightness.dark),
      home: WatchLoggingScreen(state: state),
    ),
  );
  await tester.pump();
  return state;
}

void main() {
  for (final side in const [800.0, 227.0, 192.0]) {
    testWidgets('S-31808 ${side.round()} the caption joins the reading', (
      tester,
    ) async {
      await _pump(
        tester,
        side: side,
        plannedSets: _alphaRows,
        heartRate: true,
        logOneSet: true,
      );

      final line = find.text('Set 2 of 3  ·  130 bpm');
      expect(line, findsOneWidget);
      final rect = tester.getRect(line);
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(side));
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(
        tester.getRect(find.text('Alpha Press')).bottom,
        lessThanOrEqualTo(rect.top),
        reason: 'the name sits above the status line',
      );
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('S-31808 ${side.round()} the caption alone, no reading', (
      tester,
    ) async {
      await _pump(tester, side: side, plannedSets: _alphaRows, logOneSet: true);

      expect(find.text('Set 2 of 3'), findsOneWidget);
      expect(find.textContaining('bpm'), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('S-31808 ${side.round()} a hold shows the reading alone', (
      tester,
    ) async {
      await _pump(
        tester,
        side: side,
        effortKind: 'drill',
        capabilities: const ['hold', 'time'],
        plannedSets: _alphaRows,
        heartRate: true,
      );

      expect(_textsStartingSet(), findsNothing);
      expect(find.text('130 bpm'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('S-31808 192 a round shows countdown and reading, no caption', (
    tester,
  ) async {
    await _pump(
      tester,
      side: 192,
      effortKind: 'round',
      capabilities: const ['time', 'rounds'],
      heartRate: true,
      roundCountdown: true,
    );

    // The countdown is the big readout now (plan 330b): the header carries the
    // period and the reading, never a "left" line, and still no caption.
    expect(find.text('1:00'), findsOneWidget);
    expect(find.textContaining('left'), findsNothing);
    expect(find.textContaining('1  ·  130 bpm'), findsOneWidget);
    expect(_textsStartingSet(), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'S-31808 192 neither a caption nor a reading draws no status line',
    (tester) async {
      await _pump(
        tester,
        side: 192,
        effortKind: 'drill',
        capabilities: const ['hold', 'time'],
      );

      expect(_textsStartingSet(), findsNothing);
      expect(find.textContaining('bpm'), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'S-31808 800 neither a caption nor a reading draws no empty status line',
    (tester) async {
      await _pump(
        tester,
        side: 800,
        effortKind: 'drill',
        capabilities: const ['hold', 'time'],
      );

      expect(_textsStartingSet(), findsNothing);
      expect(find.textContaining('bpm'), findsNothing);
      // The roomy header draws a status line only when it has something to say:
      // an empty one would still take a row of height.
      expect(find.text(''), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
    },
  );
}
