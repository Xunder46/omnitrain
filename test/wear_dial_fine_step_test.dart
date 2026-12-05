// Watch dial fine step — the new scenario tests for plan 340 group C
// (S-34004 the fine step, S-34005 the detent tick, S-34006 the portion labels).
//
// Plan: `.work/2026-11-29-340-wear-small-parity-items-plan/`.
//
// Mock-first: in-memory stores, a fake clock, explicit `pump` — never
// `pumpAndSettle` (the screens keep tickers and a cue's taps are `Timer`s).
// State is arranged with awaits before `pumpWidget`.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omnitrain/core/sync_protocol/message_validator.dart';
import 'package:omnitrain/core/sync_protocol/wire_limits.dart';
import 'package:omnitrain/core/utils/unit_formatter.dart';
import 'package:omnitrain/watch/logging/watch_logging_screen.dart';
import 'package:omnitrain/watch/logging/watch_logging_state.dart';
import 'package:omnitrain/watch/logging/watch_metric_stepping.dart';
import 'package:omnitrain/watch/logging/watch_timer_haptics.dart';
import 'package:omnitrain/watch/nutrition/watch_nutrition_screen.dart';
import 'package:omnitrain/watch/nutrition/watch_nutrition_state.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/session/watch_session_store.dart';

const String _protocolRoot = 'watch/sync_protocol';

/// Deterministic clock: the surfaces read time only through an injected clock.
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

Map<String, Object?> _asObject(Object? value) =>
    (value as Map).cast<String, Object?>();

Map<String, Object?> _readJson(String relativePath) => _asObject(
  jsonDecode(
    File('${Directory.current.path}/$relativePath').readAsStringSync(),
  ),
);

/// Every schema document, keyed the way `$ref` addresses it.
SyncProtocolValidator _validator() {
  final root = Directory('${Directory.current.path}/$_protocolRoot/schemas');
  return SyncProtocolValidator({
    for (final file in root.listSync(recursive: true).whereType<File>())
      if (file.path.endsWith('.json'))
        file.path.substring(root.path.length + 1).replaceAll(r'\', '/'): jsonDecode(
          file.readAsStringSync(),
        ),
  });
}

/// The `foods_down` fixture the wrist quick-logs from.
Map<String, Object?> _foodsDown() =>
    _readJson('$_protocolRoot/fixtures/valid/foods_down.json');

/// The recording fake the screens pass in: every cue is counted.
class _Haptics implements WatchHaptics {
  final List<WatchTimerMilestone> plays = [];
  int pings = 0;
  int records = 0;
  int logged = 0;
  int nexts = 0;
  int finishes = 0;
  int detents = 0;

  @override
  void play(WatchTimerMilestone milestone) => plays.add(milestone);

  @override
  void playRestPing() => pings++;

  @override
  void playPersonalRecord() => records++;

  @override
  void playLogged() => logged++;

  @override
  void playNext() => nexts++;

  @override
  void playFinished() => finishes++;

  @override
  void playDetent() => detents++;
}

/// The nutrition state a user sees once the phone has synced the food list,
/// over an in-memory store — the harness `watch_nutrition_quick_log_test.dart`
/// builds, copied.
class _NutritionHarness {
  _NutritionHarness()
    : clock = _Clock(DateTime.utc(2026, 7, 13, 12)),
      store = InMemoryWatchSessionStore();

  final _Clock clock;
  final WatchSessionStore store;
  final List<Map<String, Object?>> emitted = [];

  int _ids = 0;

  WatchSessionEngine engine() => WatchSessionEngine(
    store,
    onEmit: emitted.add,
    validator: _validator(),
    clock: clock.call,
    idFactory: () => 'rec-${++_ids}',
  );

  Future<WatchSessionEngine> runningEngine() async {
    final live = engine();
    await live.restore();
    return live;
  }

  Future<WatchNutritionState> syncedNutritionState(
    WatchSessionEngine engine,
  ) async {
    final state = WatchNutritionState(
      engine: engine,
      store: store,
      validator: _validator(),
      clock: clock.call,
    );
    await state.restore();
    await state.applyFoodsDown(_foodsDown());
    return state;
  }
}

/// `HapticFeedback.vibrate` — every impact arrives under this method name.
const String _vibrateMethod = 'HapticFeedback.vibrate';
const String _selection = 'HapticFeedbackType.selectionClick';

/// One platform call the mock channel saw: the method, the arguments, and the
/// fake-clock offset it fired at.
class _PlatformTap {
  _PlatformTap(this.method, this.arguments, this.elapsedMs);

  final String method;
  final Object? arguments;
  final int elapsedMs;
}

/// Captures the platform channel's haptic calls with the fake-clock offset
/// each fired at — the recorder `test/wear_haptics_parity_test.dart` uses.
class _PlatformRecorder {
  _PlatformRecorder(this._tester);

  final WidgetTester _tester;
  final List<_PlatformTap> calls = [];
  int _elapsedMs = 0;

  void install() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method.startsWith('HapticFeedback')) {
            calls.add(_PlatformTap(call.method, call.arguments, _elapsedMs));
          }
          return null;
        });
  }

  void uninstall() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  }

  /// Runs the fake clock forward by [by], so a tap scheduled at an offset
  /// records that exact offset.
  Future<void> advance(Duration by) async {
    _elapsedMs += by.inMilliseconds;
    await _tester.pump(by);
  }

  List<(String, Object?, int)> get pattern => [
    for (final call in calls) (call.method, call.arguments, call.elapsedMs),
  ];
}

void main() {
  late _Clock clock;
  late List<Map<String, Object?>> emitted;

  setUp(() {
    clock = _Clock(DateTime.utc(2026, 7, 13, 17));
    emitted = [];
  });

  Future<WatchLoggingState> surfaceFor(
    String? modality,
    Map<String, Object?> slot, {
    WatchUnitPreferences units = const WatchUnitPreferences(),
  }) async {
    final engine = WatchSessionEngine(
      InMemoryWatchSessionStore(),
      clock: clock.call,
      onEmit: emitted.add,
    );
    await engine.createSession(modality: modality, exercises: [slot]);
    return WatchLoggingState(engine: engine, clock: clock.call, units: units);
  }

  double fieldValue(WatchLoggingState surface, String metricKey) =>
      surface.fields.firstWhere((field) => field.metricKey == metricKey).value;

  Future<void> pumpSurface(
    WidgetTester tester,
    WatchLoggingState surface,
    _Haptics haptics,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: WatchLoggingScreen(state: surface, haptics: haptics),
      ),
    );
    await tester.pump();
  }

  group('S-34004 the fine step', () {
    test('S-34004 the fine step is one unit of the digit', () {
      expect(
        WatchMetricStepping.fineStepFor(WatchMetricKey.weight),
        closeTo(1, 1e-9),
      );
      expect(
        WatchMetricStepping.fineStepFor(WatchMetricKey.extraWeight),
        closeTo(1, 1e-9),
      );
      expect(
        WatchMetricStepping.fineStepFor(
          WatchMetricKey.weight,
          units: const WatchUnitPreferences(weightUnit: 'lbs'),
        ),
        closeTo(UnitFormatter.toKilograms(1, 'lbs'), 1e-9),
      );
      expect(
        WatchMetricStepping.fineStepFor(WatchMetricKey.duration),
        closeTo(1, 1e-9),
      );
      expect(
        WatchMetricStepping.fineStepFor(WatchMetricKey.roundDuration),
        closeTo(1, 1e-9),
      );

      for (final metricKey in [WatchMetricKey.reps, WatchMetricKey.rounds]) {
        expect(
          WatchMetricStepping.fineStepFor(metricKey),
          closeTo(WatchMetricStepping.stepFor(metricKey), 1e-9),
          reason: '$metricKey already moves one digit per detent',
        );
      }
      const miles = WatchUnitPreferences(distanceUnit: 'miles');
      expect(
        WatchMetricStepping.fineStepFor(WatchMetricKey.distance, units: miles),
        closeTo(
          WatchMetricStepping.stepFor(WatchMetricKey.distance, units: miles),
          1e-9,
        ),
      );
    });

    test('S-34004 the quick step is unchanged', () {
      expect(
        WatchMetricStepping.stepFor(WatchMetricKey.weight),
        closeTo(2.5, 1e-9),
      );
      expect(
        WatchMetricStepping.stepFor(
          WatchMetricKey.weight,
          units: const WatchUnitPreferences(weightUnit: 'lbs'),
        ),
        closeTo(UnitFormatter.toKilograms(5, 'lbs'), 1e-9),
      );
      expect(
        WatchMetricStepping.stepFor(WatchMetricKey.duration),
        closeTo(5, 1e-9),
      );
    });

    test('S-34004 adjust takes the fine step only when asked', () {
      expect(
        WatchMetricStepping.adjust(
          60,
          metricKey: WatchMetricKey.weight,
          detents: 2,
          fine: true,
        ),
        closeTo(62, 1e-9),
      );
      expect(
        WatchMetricStepping.adjust(
          60,
          metricKey: WatchMetricKey.weight,
          detents: -1,
          fine: true,
        ),
        closeTo(59, 1e-9),
      );
      expect(
        WatchMetricStepping.adjust(
          60,
          metricKey: WatchMetricKey.weight,
          detents: 1,
        ),
        closeTo(62.5, 1e-9),
        reason: 'without fine, the quick step',
      );
      expect(
        WatchMetricStepping.adjust(
          30,
          metricKey: WatchMetricKey.duration,
          detents: 3,
          fine: true,
        ),
        closeTo(33, 1e-9),
      );
      expect(
        WatchMetricStepping.adjust(
          30,
          metricKey: WatchMetricKey.duration,
          detents: 3,
        ),
        closeTo(45, 1e-9),
        reason: 'without fine, the quick step',
      );

      // The clamps hold on the fine path too.
      expect(
        WatchMetricStepping.adjust(
          1,
          metricKey: WatchMetricKey.reps,
          detents: -1,
          fine: true,
        ),
        closeTo(1, 1e-9),
      );
      expect(
        WatchMetricStepping.adjust(
          WireLimits.minLoadKg,
          metricKey: WatchMetricKey.weight,
          detents: -1,
          fine: true,
        ),
        closeTo(WireLimits.minLoadKg, 1e-9),
      );
      expect(
        WatchMetricStepping.adjust(
          0.5,
          metricKey: WatchMetricKey.duration,
          detents: -1,
          fine: true,
        ),
        closeTo(0, 1e-9),
      );
      expect(
        WatchMetricStepping.adjust(
          1.5,
          metricKey: WatchMetricKey.roundDuration,
          detents: -1,
          fine: true,
        ),
        closeTo(1, 1e-9),
      );
    });
  });

  group('S-34004 the logging screen turns and buttons', () {
    testWidgets(
      'S-34004 a turn on the weight row moves one kilogram, the buttons move 2.5',
      (tester) async {
        final haptics = _Haptics();
        final surface = await surfaceFor(
          'resistance_lifting',
          _slot('sx-bench', ['reps', 'sets', 'load']),
        );
        await pumpSurface(tester, surface, haptics);

        // The screen's own word names the row: load reads as "Load".
        final before = fieldValue(surface, WatchMetricKey.weight);
        final rowCentre = tester.getCenter(find.text('Load'));
        tester.binding.handlePointerEvent(
          PointerScrollEvent(
            position: rowCentre,
            scrollDelta: const Offset(0, -WatchLoggingScreen.pointsPerDetent),
          ),
        );
        await tester.pump();
        expect(
          fieldValue(surface, WatchMetricKey.weight),
          closeTo(before + 1, 1e-9),
        );

        await tester.tap(find.byTooltip('More Load'));
        await tester.pump();
        expect(
          fieldValue(surface, WatchMetricKey.weight),
          closeTo(before + 3.5, 1e-9),
          reason: 'the plus button keeps the quick step',
        );

        await tester.tap(find.byTooltip('Less Load'));
        await tester.pump();
        expect(
          fieldValue(surface, WatchMetricKey.weight),
          closeTo(before + 1, 1e-9),
        );
      },
    );

    testWidgets(
      'S-34004 a turn on a duration row moves one second, the buttons five',
      (tester) async {
        final haptics = _Haptics();
        // The one duration row the wrist lets the user dial: a round's length,
        // dialled before its clock starts (a hold's length is its clock, a
        // timed effort has no length row).
        final surface = await surfaceFor(
          'sports',
          _slot('sx-period', ['time', 'rounds']),
        );
        await pumpSurface(tester, surface, haptics);

        expect(find.text('Period length'), findsOneWidget);
        final before = fieldValue(surface, WatchMetricKey.roundDuration);
        final rowCentre = tester.getCenter(find.text('Period length'));
        tester.binding.handlePointerEvent(
          PointerScrollEvent(
            position: rowCentre,
            scrollDelta: const Offset(0, -WatchLoggingScreen.pointsPerDetent),
          ),
        );
        await tester.pump();
        expect(
          fieldValue(surface, WatchMetricKey.roundDuration),
          closeTo(before + 1, 1e-9),
        );

        await tester.tap(find.byTooltip('More Period length'));
        await tester.pump();
        expect(
          fieldValue(surface, WatchMetricKey.roundDuration),
          closeTo(before + 6, 1e-9),
          reason: 'the plus button keeps the five-second step',
        );
      },
    );
  });

  group('S-34005 the detent tick', () {
    testWidgets(
      'S-34005 a turn that completes a detent ticks once, half a detent does not',
      (tester) async {
        final haptics = _Haptics();
        final surface = await surfaceFor(
          'resistance_lifting',
          _slot('sx-bench', ['reps', 'sets', 'load']),
        );
        await pumpSurface(tester, surface, haptics);

        final centre = tester.getCenter(find.text('Reps'));
        void turn(double travel) {
          tester.binding.handlePointerEvent(
            PointerScrollEvent(
              position: centre,
              scrollDelta: Offset(0, travel),
            ),
          );
        }

        expect(haptics.detents, 0);
        turn(-WatchLoggingScreen.pointsPerDetent / 2);
        await tester.pump();
        expect(
          haptics.detents,
          0,
          reason: 'half a detent is carried, not ticked',
        );

        turn(-WatchLoggingScreen.pointsPerDetent / 2);
        await tester.pump();
        expect(
          haptics.detents,
          1,
          reason: 'the carried travel completes the detent',
        );

        turn(-WatchLoggingScreen.pointsPerDetent);
        await tester.pump();
        expect(haptics.detents, 2);
      },
    );

    testWidgets('S-34005 the buttons do not tick', (tester) async {
      final haptics = _Haptics();
      final surface = await surfaceFor(
        'resistance_lifting',
        _slot('sx-bench', ['reps', 'sets', 'load']),
      );
      await pumpSurface(tester, surface, haptics);

      await tester.tap(find.byTooltip('More Reps'));
      await tester.pump();
      await tester.tap(find.byTooltip('Less Reps'));
      await tester.pump();

      expect(haptics.detents, 0);
    });

    testWidgets('S-34005 the food portion ticks per detent too', (
      tester,
    ) async {
      final haptics = _Haptics();
      final harness = _NutritionHarness();
      final state = await harness.syncedNutritionState(
        await harness.runningEngine(),
      );
      state.select('food-oatmeal');

      await tester.pumpWidget(
        MaterialApp(
          home: WatchNutritionScreen(state: state, haptics: haptics),
        ),
      );
      await tester.pump();

      final centre = tester.getCenter(find.text(state.portionLabel));
      final before = state.servings;

      tester.binding.handlePointerEvent(
        PointerScrollEvent(
          position: centre,
          scrollDelta: const Offset(0, -WatchLoggingScreen.pointsPerDetent / 2),
        ),
      );
      await tester.pump();
      expect(haptics.detents, 0, reason: 'half a detent does not tick');
      expect(state.servings, closeTo(before, 1e-9));

      tester.binding.handlePointerEvent(
        PointerScrollEvent(
          position: centre,
          scrollDelta: const Offset(0, -WatchLoggingScreen.pointsPerDetent),
        ),
      );
      await tester.pump();
      expect(haptics.detents, 1);
      expect(
        state.servings,
        closeTo(before + WatchNutritionPortion.stepServings, 1e-9),
      );
    });

    testWidgets(
      'S-34005 SystemWatchHaptics.playDetent is one selection click',
      (tester) async {
        final recorder = _PlatformRecorder(tester);
        recorder.install();
        addTearDown(recorder.uninstall);

        const SystemWatchHaptics().playDetent();
        await tester.pump();
        await recorder.advance(const Duration(seconds: 2));

        expect(recorder.pattern, [
          (_vibrateMethod, _selection, 0),
        ], reason: 'the same single click playNext plays');
      },
    );
  });

  group('S-34006 the portion buttons\' names', () {
    testWidgets('S-34006 the portion buttons are named Less and More', (
      tester,
    ) async {
      final harness = _NutritionHarness();
      final state = await harness.syncedNutritionState(
        await harness.runningEngine(),
      );
      state.select('food-oatmeal');

      await tester.pumpWidget(
        MaterialApp(home: WatchNutritionScreen(state: state)),
      );
      await tester.pump();

      final down = tester.widget<IconButton>(
        find.descendant(
          of: find.byKey(WatchNutritionScreen.stepDownKey),
          matching: find.byType(IconButton),
        ),
      );
      final up = tester.widget<IconButton>(
        find.descendant(
          of: find.byKey(WatchNutritionScreen.stepUpKey),
          matching: find.byType(IconButton),
        ),
      );
      expect(down.tooltip, 'Less');
      expect(up.tooltip, 'More');
      expect(find.byTooltip('Less food'), findsNothing);
      expect(find.byTooltip('More food'), findsNothing);
    });
  });

  group('S-34005 a refused turn does not tick', () {
    test('S-34005 adjust says whether the value moved', () async {
      final surface = await surfaceFor(
        'resistance_lifting',
        _slot('sx-bench', ['reps', 'sets', 'load']),
      );

      expect(surface.adjust(WatchMetricKey.reps, 1), isTrue);
      expect(surface.adjust('not-a-metric', 1), isFalse);
      expect(
        surface.adjust(WatchMetricKey.distance, 1),
        isFalse,
        reason: 'a metric the exercise does not carry does nothing',
      );
    });

    testWidgets('S-34005 a turn the state refuses plays no tick', (
      tester,
    ) async {
      final haptics = _Haptics();
      final engine = WatchSessionEngine(
        InMemoryWatchSessionStore(),
        clock: clock.call,
        onEmit: emitted.add,
      );
      await engine.createSession(
        modality: 'resistance_lifting',
        exercises: [
          _slot('sx-bench', ['reps', 'sets', 'load']),
        ],
      );
      final surface = _RefusingState(engine: engine, clock: clock.call);
      await pumpSurface(tester, surface, haptics);

      final centre = tester.getCenter(find.text('Reps'));
      tester.binding.handlePointerEvent(
        PointerScrollEvent(
          position: centre,
          scrollDelta: const Offset(0, -WatchLoggingScreen.pointsPerDetent),
        ),
      );
      await tester.pump();

      expect(surface.refused, 1, reason: 'the turn reached the state');
      expect(haptics.detents, 0, reason: 'a refused turn does not tick');
    });
  });
}

/// A state that refuses every turn, as a row a sensor just started keeping does.
class _RefusingState extends WatchLoggingState {
  _RefusingState({required super.engine, super.clock});

  int refused = 0;

  @override
  bool adjust(String metricKey, double detents, {bool fine = false}) {
    refused++;
    return false;
  }
}
