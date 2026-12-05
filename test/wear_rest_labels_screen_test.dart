// The Wear rest screen's two lines, its Next and its hint (plan 316, unit
// 316b, phase P4).
//
// Plan: `docs/plans/2026-11-23-316-wear-rest-lines-plan/
// 2026-11-23-316-wear-rest-lines-plan.md`
//   S-31613 the two lines fit, and keep their order around the clock, at
//           800x600, 227 and 192 dp
//   S-31614 Next opens the exercise the line names; with sets left it stays
//   S-31616 the Next button carries the next line as its hint
//
// Plain `testWidgets` throughout, arranged with awaits BEFORE the first
// `pumpWidget`; never a real `Future.delayed` (FakeAsync hangs) and never
// `pumpAndSettle` (the screens own 1 s periodic timers, which never settle):
// every wait is an explicit `pump`. The screen-only tests are Mock-first: an
// in-memory store, a hand-moved `_Clock` and a session built through the
// engine; the shell test is the `_Harness` of `test/wear_logging_layout_test.dart`
// over the same store and a fake radio. Every test hands the tree back with a
// final `SizedBox` pump so no ticker outlives it.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain_watch_link/omnitrain_watch_link.dart';

import 'package:omnitrain/core/constants/omni_theme.dart';
import 'package:omnitrain/watch/app/wear_app.dart';
import 'package:omnitrain/watch/app/wear_watch_transport.dart';
import 'package:omnitrain/watch/logging/watch_logging_state.dart';
import 'package:omnitrain/watch/logging/watch_rest_screen.dart';
import 'package:omnitrain/watch/nutrition/watch_nutrition_state.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/start/watch_session_start_paths.dart';
import 'package:omnitrain/watch/start/watch_sync_orchestrator.dart';
import 'package:omnitrain/watch/widgets/watch_controls.dart';

/// The fixture's words (plan 316, S-31601 and S-31602): the unusual names are
/// the point — a real workout never looks like the fixture.
const String _nowPlanMet = 'Single-Leg Glute Bridge Hold · Set 3 done';
const String _nextExercise = 'Next exercise: Bravo Row · Set 1 of 2';
const String _nowSetsLeft = 'Single-Leg Glute Bridge Hold · Set 1 done';
const String _nextSet = 'Next set: Set 2 of 3';

/// Deterministic clock: the engine and the surface read time only through an
/// injected clock, so nothing here waits on the real one.
class _Clock {
  _Clock(this.now);

  DateTime now;

  DateTime call() => now;

  void advance(Duration delta) => now = now.add(delta);
}

/// The Alpha / Bravo ladder the fixture names: Alpha plans 3 sets, Bravo 2.
List<Map<String, Object?>> _ladder() => [
  {
    'sessionExerciseId': 'sx-a',
    'exerciseId': 'ex-a',
    'name': 'Single-Leg Glute Bridge Hold',
    'capabilities': <String>['reps', 'sets', 'load'],
    'plannedSets': [
      for (var i = 0; i < 3; i++) {'reps': 8, 'loadKg': 40.0},
    ],
  },
  {
    'sessionExerciseId': 'sx-b',
    'exerciseId': 'ex-b',
    'name': 'Bravo Row',
    'capabilities': <String>['reps', 'sets', 'load'],
    'plannedSets': [
      for (var i = 0; i < 2; i++) {'reps': 8, 'loadKg': 40.0},
    ],
  },
];

/// A resting surface over the ladder with [loggedSets] sets logged through
/// `log()` itself (each log ends the previous rest and starts a new one); the
/// clock is moved a few seconds between logs and not after the last, so the
/// open rest reads `0:00`.
Future<WatchLoggingState> _restSurface({
  required _Clock clock,
  required int loggedSets,
}) async {
  final engine = WatchSessionEngine(
    InMemoryWatchSessionStore(),
    clock: clock.call,
  );
  await engine.createSession(
    modality: 'resistance_lifting',
    exercises: _ladder(),
  );
  final surface = WatchLoggingState(engine: engine, clock: clock.call);
  for (var i = 0; i < loggedSets; i++) {
    if (i > 0) clock.advance(const Duration(seconds: 5));
    await surface.log();
  }
  return surface;
}

void _setView(WidgetTester tester, double width, double height) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.reset);
}

/// The screen's own default advance: it never moves, so a bare screen still
/// ends its rest (the production `_stay`, spelled locally).
Future<bool> _stay(String slotId) async => false;

/// Builds the bare rest screen the way the plan's S-31613 spells it: an
/// arrange-first helper, so every await is done before the first `pumpWidget`.
Future<WatchLoggingState> _pumpRestScreen(
  WidgetTester tester, {
  required double width,
  required double height,
  required int loggedSets,
  Future<bool> Function(String slotId)? advance,
  VoidCallback? onNext,
}) async {
  _setView(tester, width, height);
  final surface = await _restSurface(
    clock: _Clock(DateTime.utc(2026, 11, 23, 10)),
    loggedSets: loggedSets,
  );
  await tester.pumpWidget(
    MaterialApp(
      home: WatchRestScreen(
        state: surface,
        advance: advance ?? _stay,
        onNext: onNext ?? () {},
      ),
    ),
  );
  await tester.pump();
  return surface;
}

void main() {
  setUp(_mockRadio);
  tearDown(() {
    _messenger.setMockMethodCallHandler(_methods, null);
    _messenger.setMockStreamHandler(_events, null);
  });

  group('S-31613 the rest screen draws the two lines', () {
    // The three sizes the plan names, one test each: the compact watches and
    // the roomy default window.
    for (final (String name, double width, double height) in const [
      ('at 800x600', 800, 600),
      ('at 227 dp', 227, 227),
      ('at 192 dp', 192, 192),
    ]) {
      testWidgets('S-31613 the rest screen draws the two lines $name', (
        tester,
      ) async {
        final surface = await _pumpRestScreen(
          tester,
          width: width,
          height: height,
          loggedSets: 3,
        );

        // The strings themselves, read once from the getter and asserted
        // literally: the screen draws what the rule says, not what this file
        // guesses.
        expect(surface.restLabels.now, _nowPlanMet);
        expect(surface.restLabels.next, _nextExercise);

        expect(tester.takeException(), isNull);
        expect(find.text(_nowPlanMet), findsOneWidget);
        expect(find.text(_nextExercise), findsOneWidget);

        // The order that must win: what was just done, the clock, what comes
        // next, the button.
        final nowRect = tester.getRect(find.text(_nowPlanMet));
        final clockRect = tester.getRect(find.text('0:00'));
        final nextLineRect = tester.getRect(find.text(_nextExercise));
        final buttonRect = tester.getRect(
          find.widgetWithText(FilledButton, 'Next'),
        );
        expect(nowRect.bottom, lessThanOrEqualTo(clockRect.top));
        expect(clockRect.bottom, lessThanOrEqualTo(nextLineRect.top));
        expect(nextLineRect.bottom, lessThanOrEqualTo(buttonRect.top));

        // The button stays inside the view and keeps its design-system
        // height: the compact token at the two watch sizes, the roomy one at
        // 800x600.
        expect(buttonRect.left, greaterThanOrEqualTo(0));
        expect(buttonRect.right, lessThanOrEqualTo(width));
        expect(buttonRect.bottom, lessThanOrEqualTo(height));
        expect(
          buttonRect.height,
          height < WatchLayout.compactBelow
              ? WatchLayout.compactButtonHeight
              : OmniTheme.buttonPrimaryHeight,
        );

        // Hand the tree back so the screen's 1 s ticker does not outlive it.
        await tester.pumpWidget(const SizedBox());
      });
    }
  });

  group('S-31614 Next opens the exercise the line names', () {
    testWidgets('with the plan met it moves and ends the rest', (tester) async {
      _setView(tester, 800, 600);
      final surface = await _restSurface(
        clock: _Clock(DateTime.utc(2026, 11, 23, 10)),
        loggedSets: 3,
      );
      var nextRuns = 0;
      final advanceCalls = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: WatchRestScreen(
            state: surface,
            advance: (slotId) async {
              advanceCalls.add(slotId);
              return (await surface.engine.selectExercise(slotId)) != null;
            },
            onNext: () => nextRuns++,
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pump();
      await tester.pump();

      expect(
        surface.engine.currentExercise?['sessionExerciseId'],
        'sx-b',
        reason: 'the line names Bravo Row, so Next opens it',
      );
      expect(
        surface.isResting,
        isFalse,
        reason: 'the rest ends after the move',
      );
      expect(nextRuns, 1, reason: 'the shell still returns to logging');
      expect(advanceCalls, ['sx-b'], reason: 'the jump is asked once');

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('with sets left it stays on the exercise', (tester) async {
      _setView(tester, 800, 600);
      final surface = await _restSurface(
        clock: _Clock(DateTime.utc(2026, 11, 23, 10)),
        loggedSets: 1,
      );
      var nextRuns = 0;
      final advanceCalls = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: WatchRestScreen(
            state: surface,
            advance: (slotId) async {
              advanceCalls.add(slotId);
              return (await surface.engine.selectExercise(slotId)) != null;
            },
            onNext: () => nextRuns++,
          ),
        ),
      );
      await tester.pump();

      // The strings, asserted literally at the state this test arranges.
      expect(surface.restLabels.now, _nowSetsLeft);
      expect(surface.restLabels.next, _nextSet);

      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pump();
      await tester.pump();

      expect(
        surface.engine.currentExercise?['sessionExerciseId'],
        'sx-a',
        reason: 'the next line is a set count, so there is nowhere to move',
      );
      expect(surface.isResting, isFalse);
      expect(nextRuns, 1);
      expect(
        advanceCalls,
        isEmpty,
        reason:
            'the advance closure is never asked when the line names no '
            'exercise',
      );

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a refused advance still ends the rest', (tester) async {
      _setView(tester, 800, 600);
      final surface = await _restSurface(
        clock: _Clock(DateTime.utc(2026, 11, 23, 10)),
        loggedSets: 3,
      );
      var nextRuns = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: WatchRestScreen(
            state: surface,
            advance: (slotId) async => false,
            onNext: () => nextRuns++,
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pump();
      await tester.pump();

      expect(
        surface.engine.currentExercise?['sessionExerciseId'],
        'sx-a',
        reason: 'the jump was refused, so the session stays',
      );
      expect(surface.isResting, isFalse, reason: 'the rest ends anyway');
      expect(nextRuns, 1);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the move happens before the rest ends', (tester) async {
      _setView(tester, 800, 600);
      final surface = await _restSurface(
        clock: _Clock(DateTime.utc(2026, 11, 23, 10)),
        loggedSets: 3,
      );
      final restingAtAdvance = <bool>[];
      await tester.pumpWidget(
        MaterialApp(
          home: WatchRestScreen(
            state: surface,
            advance: (slotId) async {
              restingAtAdvance.add(surface.isResting);
              return (await surface.engine.selectExercise(slotId)) != null;
            },
            onNext: () {},
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pump();
      await tester.pump();

      expect(
        restingAtAdvance,
        [true],
        reason:
            'the shell swaps the rest screen for the logger the instant '
            'the rest ends, so the move must come first',
      );

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the shell passes the menu\'s jump to the screen\'s Next', (
      tester,
    ) async {
      _setView(tester, 800, 600);
      final harness = _Harness();
      await harness.engine.createSession(
        modality: 'resistance_lifting',
        exercises: _ladder(),
      );
      await _open(tester, harness);

      // Log until Alpha's plan is met: three Log taps, each pumped before the
      // shell's 1 s ticker moves the surface to the rest screen.
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.widgetWithText(FilledButton, 'Log'));
        await tester.pump();
      }
      var sawNext = false;
      for (var i = 0; i < 8 && !sawNext; i++) {
        await tester.pump(const Duration(milliseconds: 1050));
        sawNext = find.text('Next').evaluate().isNotEmpty;
      }
      expect(sawNext, isTrue, reason: 'the third log opens a rest');

      expect(find.text(_nowPlanMet), findsOneWidget);
      expect(find.text(_nextExercise), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pump();
      await tester.pump();

      // The rest screen is gone and the logging surface is on the exercise
      // the line named: no Next control, no next-exercise line left over.
      expect(find.text('Bravo Row'), findsOneWidget);
      expect(find.text('Next'), findsNothing);
      expect(find.textContaining('Next exercise'), findsNothing);

      await tester.pumpWidget(const SizedBox());
    });
  });

  group('S-31616 the Next button carries the next line as its hint', () {
    testWidgets('the plan-met hint', (tester) async {
      final surface = await _pumpRestScreen(
        tester,
        width: 800,
        height: 600,
        loggedSets: 3,
      );
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          home: WatchRestScreen(state: surface, onNext: () {}),
        ),
      );
      await tester.pump();

      final button = find.widgetWithText(FilledButton, 'Next');
      // The hint rides on the `Semantics` that wraps the button (D-31606);
      // `getSemantics` on the button itself reads the button's own node, whose
      // hint is empty.
      expect(
        tester
            .getSemantics(
              find.ancestor(of: button, matching: find.byType(Semantics)).first,
            )
            .hint,
        _nextExercise,
      );

      await tester.pumpWidget(const SizedBox());
      handle.dispose();
    });

    testWidgets('the sets-left hint', (tester) async {
      final surface = await _pumpRestScreen(
        tester,
        width: 800,
        height: 600,
        loggedSets: 1,
      );
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          home: WatchRestScreen(state: surface, onNext: () {}),
        ),
      );
      await tester.pump();

      final button = find.widgetWithText(FilledButton, 'Next');
      expect(
        tester
            .getSemantics(
              find.ancestor(of: button, matching: find.byType(Semantics)).first,
            )
            .hint,
        _nextSet,
      );

      await tester.pumpWidget(const SizedBox());
      handle.dispose();
    });
  });
}

const MethodChannel _methods = MethodChannel('omnitrain/watch_link/methods');
const EventChannel _events = EventChannel('omnitrain/watch_link/events');

TestDefaultBinaryMessenger get _messenger =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

/// The shell's graph, built the way `wear_main.dart` builds it but over an
/// in-memory store and a fake radio — the harness of
/// `test/wear_logging_layout_test.dart`, copied.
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

  Widget app() => WearApp(
    engine: engine,
    paths: paths,
    nutrition: nutrition,
    orchestrator: orchestrator,
    transport: transport,
  );
}

Future<void> _open(WidgetTester tester, _Harness harness) async {
  await tester.pumpWidget(harness.app());
  // Restore, the status read and the first frame: all microtasks, no clock.
  for (var i = 0; i < 8; i++) {
    await tester.pump();
  }
}

void _mockRadio() {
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
}
