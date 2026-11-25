// The Wear logging screen draws a bodyweight set's weight row exactly like a
// loaded set's: the same two rows, the same labels, and the Log button in the
// same place (plan 320, D-32001 and S-32007). A set effort always offers its
// weight — added weight on a loaded slot, or, negative, assist on a bodyweight
// one — so a slot that never carried `load` cannot overflow a small screen
// with a row it did not have before.
//
// Plan: `docs/plans/2026-11-24-320-wear-bodyweight-load-plan/
// 2026-11-24-320-wear-bodyweight-load-plan.md`
//   S-32007 `Push Alpha` and `Bench Alpha` at 800x600, 227x227 and 192x192:
//   the same two rows, the Log button inside the view and at the same rect,
//   the weight row showing its value and unit.
//
// Plain `testWidgets`; never a real `Future.delayed`; the screen owns a 1 s
// ticker, so `pumpAndSettle` is never used — every wait is an explicit `pump`,
// and the tree is replaced with a `SizedBox` at the end so the ticker cannot
// outlive a test. The fixture clock is fixed, so no real-clock thresholds.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omnitrain/watch/logging/watch_logging_screen.dart';
import 'package:omnitrain/watch/logging/watch_logging_state.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/widgets/watch_controls.dart';

/// Deterministic clock: nothing on this screen is asserted against
/// `DateTime.now()`, and the ticker only rebuilds.
class _Clock {
  _Clock(this.now);

  DateTime now;

  DateTime call() => now;
}

/// The texts the two rows really print. Compact (below [WatchLayout.compactBelow])
/// folds the unit into the label as `Load · kg`; the roomy layout prints `Load`
/// and the unit `kg` as two texts.
List<String> _rowLabels(double side) =>
    side < WatchLayout.compactBelow
    ? const ['Reps', 'Load · kg']
    : const ['Reps', 'Load', 'kg'];

void _expectInsideView(Rect rect, double side) {
  expect(rect.left, greaterThanOrEqualTo(0));
  expect(rect.right, lessThanOrEqualTo(side));
  expect(rect.bottom, lessThanOrEqualTo(side));
}

Future<void> _pump(
  WidgetTester tester, {
  required double side,
  required String name,
  required List<String> capabilities,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = Size(side, side);
  addTearDown(tester.view.reset);

  final clock = _Clock(DateTime.utc(2026, 11, 24, 10));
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
        'name': name,
        'capabilities': capabilities,
        'effortKind': 'set',
      },
    ],
  );
  final state = WatchLoggingState(engine: engine, clock: clock.call);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(useMaterial3: true, brightness: Brightness.dark),
      home: WatchLoggingScreen(state: state),
    ),
  );
  await tester.pump();
}

void main() {
  for (final side in const [800.0, 227.0, 192.0]) {
    testWidgets(
      'S-32007 ${side.round()} a bodyweight set draws the same two rows and '
      'the same Log button as a loaded one',
      (tester) async {
        await _pump(
          tester,
          side: side,
          name: 'Push Alpha',
          capabilities: const ['reps', 'sets'],
        );

        final labels = _rowLabels(side);
        final pushLogRect = tester.getRect(find.text('Log'));
        final pushCounts = <String, int>{
          for (final label in labels) label: find.text(label).evaluate().length,
        };
        final pushLabelRects = <String, Rect>{
          for (final label in labels) label: tester.getRect(find.text(label)),
        };
        expect(tester.takeException(), isNull);
        _expectInsideView(pushLogRect, side);

        // The ticker dies with its screen: the loaded slot is pumped into a
        // fresh tree, and each tree is torn down with its own `SizedBox`.
        await tester.pumpWidget(const SizedBox());

        await _pump(
          tester,
          side: side,
          name: 'Bench Alpha',
          capabilities: const ['reps', 'sets', 'load'],
        );

        final benchLogRect = tester.getRect(find.text('Log'));
        for (final label in labels) {
          expect(
            find.text(label).evaluate().length,
            pushCounts[label],
            reason: '$label is drawn the same number of times on both slots',
          );
          expect(
            tester.getRect(find.text(label)),
            pushLabelRects[label],
            reason: '$label sits where the loaded set draws it',
          );
        }
        // The assertion the scenario is about: a second row on a slot that
        // never had one changes nothing about where Log sits.
        expect(pushLogRect, benchLogRect);
        expect(tester.takeException(), isNull);
        _expectInsideView(benchLogRect, side);

        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'S-32007 ${side.round()} the weight row of a bodyweight slot shows its '
      'value and unit',
      (tester) async {
        await _pump(
          tester,
          side: side,
          name: 'Push Alpha',
          capabilities: const ['reps', 'sets'],
        );

        expect(find.text('0.0'), findsWidgets);
        if (side < WatchLayout.compactBelow) {
          expect(find.text('Load · kg'), findsWidgets);
        } else {
          expect(find.text('kg'), findsWidgets);
        }
        expect(find.text('10'), findsWidgets);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
