// Wear haptic cues — the tests for plan 337 (S-33701..S-33709).
//
// Plan: `docs/plans/2026-11-27-337-wear-haptics-parity-plan/`.
//   S-33701 a normal set plays the logged cue; a record plays the record cue,
//           never both
//   S-33702 Next, Finish confirmed, Cancel and Discard: which taps play
//   S-33703 a round, a hold and an elapsed end play three different patterns
//   S-33704 a countdown is announced once; the same-start row is not; the next
//           round is
//   S-33705 the rest ping: seven light taps 100 ms apart
//   S-33706 a logged food plays the logged cue
//   S-33707 the exact patterns through the platform channel mock
//   S-33708 Start on a timed effort plays nothing; Log plays one cue
//   S-33709 the screens default to the platform haptics, and the nutrition
//           log plays its cue after the log lands
//
// Mock-first: in-memory stores, a fake clock, explicit `pump(Duration)` —
// never `pumpAndSettle` over the screens' 1 s tickers. Every widget test ends
// with a 1 s pump so a cue's delayed taps (they are `Timer`s) have fired.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omnitrain/watch/logging/watch_logging_screen.dart';
import 'package:omnitrain/watch/logging/watch_logging_state.dart';
import 'package:omnitrain/watch/logging/watch_menu_screen.dart';
import 'package:omnitrain/watch/logging/watch_menu_state.dart';
import 'package:omnitrain/watch/logging/watch_personal_bests.dart';
import 'package:omnitrain/watch/logging/watch_rest_screen.dart';
import 'package:omnitrain/watch/logging/watch_timer_haptics.dart';
import 'package:omnitrain/watch/nutrition/watch_nutrition_screen.dart';
import 'package:omnitrain/watch/nutrition/watch_nutrition_state.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_records.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/start/watch_session_start_paths.dart';

/// Deterministic clock: the engine and the surfaces read time only through an
/// injected clock, so a countdown's end is a value, never a wait.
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

/// The recording fake the screen rigs pass in: every cue is counted, and the
/// countdown milestones are kept whole.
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

/// A logged set the wrist already holds, the shape `wear_menu_screen_test.dart`
/// hands the engine: its payload names the slot, which is what the menu counts.
Map<String, Object?> _wristSet(String entryId, String slotId) => {
  'entryId': entryId,
  'eventId': entryId,
  'kind': WatchObservationKind.set,
  'loggedAt': DateTime.utc(2026, 11, 21, 12).toIso8601String(),
  'sessionExerciseId': slotId,
  'exerciseId': 'ex-$slotId',
  'reps': 8,
  'loadKg': 40,
};

/// A `bests_down` frame, the shape `wear_personal_record_banner_test.dart`
/// uses to decide whether a log beats the standing best.
Map<String, Object?> _bestsFrame(List<Map<String, Object?>> bests) => {
  'protocolVersion': 1,
  'messageId': 'msg-bests-337',
  'type': 'bests_down',
  'origin': 'phone',
  'sentAt': '2026-11-27T15:00:00Z',
  'payload': {'generatedAt': '2026-11-27T15:00:00Z', 'bests': bests},
};

/// A frame the set beats.
final _lowFrame = _bestsFrame([
  {'exerciseId': 'ex-sx-bench', 'e1rmKg': 1},
]);

/// A frame no wrist log beats.
final _highFrame = _bestsFrame([
  {'exerciseId': 'ex-sx-bench', 'e1rmKg': 1000000, 'repsBest': 1000000},
]);

int _entryIds = 0;

/// The logging surface over an in-memory engine, with a recording haptics, the
/// rig `watch_logging_surfaces_test.dart` pumps.
class _LoggingRig {
  _LoggingRig._(this.engine, this.surface, this.haptics);

  final WatchSessionEngine engine;
  final WatchLoggingState surface;
  final _Haptics haptics;

  static Future<_LoggingRig> create({Map<String, Object?>? bestsFrame}) async {
    final clock = _Clock(DateTime.utc(2026, 11, 27, 15, 41));
    final store = InMemoryWatchSessionStore();
    final engine = WatchSessionEngine(
      store,
      clock: clock.call,
      idFactory: () => 'entry-337-${++_entryIds}',
    );
    await engine.createSession(
      modality: 'resistance_lifting',
      exercises: [_slot('sx-bench', ['reps', 'sets', 'load'])],
    );
    WatchPersonalBests? bests;
    if (bestsFrame != null) {
      bests = WatchPersonalBests(store: store);
      await bests.applyBestsDown(bestsFrame);
    }
    final surface = WatchLoggingState(
      engine: engine,
      clock: clock.call,
      idFactory: () => 'entry-337-${++_entryIds}',
      bests: bests,
    );
    return _LoggingRig._(engine, surface, _Haptics());
  }

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(home: WatchLoggingScreen(state: surface, haptics: haptics)),
    );
    await tester.pump();
  }

  Future<void> tapLog(WidgetTester tester) async {
    await tester.tap(find.text('Log'));
    for (var i = 0; i < 2; i++) {
      await tester.pump();
    }
  }
}

/// The menu over a live session, the rig `wear_effort_rating_screen_test.dart`
/// builds (`_MenuRig`): the in-memory store, a fixed clock, one session id.
class _MenuRig {
  _MenuRig() {
    engine = WatchSessionEngine(
      store,
      clock: clock.call,
      sessionIdFactory: () => 'session-337-menu',
    );
    paths = WatchSessionStartPaths(engine: engine, store: store, clock: clock.call);
  }

  final _Clock clock = _Clock(DateTime.utc(2026, 11, 27, 16, 5));
  final InMemoryWatchSessionStore store = InMemoryWatchSessionStore();
  late final WatchSessionEngine engine;
  late final WatchSessionStartPaths paths;

  Future<void> seed({required bool withLoggedSet}) async {
    await engine.createSession(
      modality: 'resistance_lifting',
      exercises: [_slot('sx-menu', ['reps', 'sets', 'load'])],
    );
    if (withLoggedSet) {
      await engine.appendObservation(_wristSet('entry-menu-337', 'sx-menu'));
    }
  }

  Future<void> pump(WidgetTester tester, _Haptics haptics) async {
    final menu = WatchMenuState(engine: engine, paths: paths);
    await tester.pumpWidget(
      MaterialApp(
        home: WatchMenuScreen(state: menu, onChanged: () {}, haptics: haptics),
      ),
    );
    await tester.pump();
  }

  /// Opens the End question: the tap, then the dialog route's animation.
  Future<void> tapEnd(WidgetTester tester) async {
    await tester.tap(find.text(WatchMenuCopy.finishLabel));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// Opens the Discard question the same way.
  Future<void> tapDiscardRow(WidgetTester tester) async {
    await tester.tap(find.text(WatchMenuCopy.discardLabel));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }
}

/// The quick-log surface with the phone's synced food list, the rig
/// `watch_nutrition_quick_log_test.dart` builds (`_Harness`).
class _NutritionRig {
  _NutritionRig._(this.state, this.haptics);

  final WatchNutritionState state;
  final _Haptics haptics;

  static Future<_NutritionRig> create() async {
    final clock = _Clock(DateTime.utc(2026, 11, 27, 18));
    final store = InMemoryWatchSessionStore();
    final engine = WatchSessionEngine(store, clock: clock.call);
    final state = WatchNutritionState(
      engine: engine,
      store: store,
      clock: clock.call,
    );
    await state.restore();
    await state.applyFoodsDown(_foodsDown());
    return _NutritionRig._(state, _Haptics());
  }

  /// The fixture the nutrition tests read, the same document the parity
  /// contract derives from.
  static Map<String, Object?> _foodsDown() =>
      (jsonDecode(
                File(
                  'watch/sync_protocol/fixtures/valid/foods_down.json',
                ).readAsStringSync(),
              )
              as Map)
          .cast<String, Object?>();

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(home: WatchNutritionScreen(state: state, haptics: haptics)),
    );
    await tester.pump();
  }
}

/// A timed effort whose clock has not begun, the rig
/// `wear_work_clock_screen_test.dart` builds for `_timed`.
class _TimedRig {
  _TimedRig._(this.surface, this.haptics);

  final WatchLoggingState surface;
  final _Haptics haptics;

  static Future<_TimedRig> create() async {
    final clock = _Clock(DateTime.utc(2026, 11, 28, 9));
    final store = InMemoryWatchSessionStore();
    final engine = WatchSessionEngine(store, clock: clock.call);
    await engine.createSession(
      modality: 'cardio_endurance',
      exercises: [
        {
          'sessionExerciseId': 'sx-timed-337',
          'exerciseId': 'ex-timed-337',
          'name': 'Slot timed',
          'capabilities': ['time', 'distance'],
          'effortKind': 'timed',
        },
      ],
    );
    return _TimedRig._(
      WatchLoggingState(engine: engine, clock: clock.call),
      _Haptics(),
    );
  }

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(home: WatchLoggingScreen(state: surface, haptics: haptics)),
    );
    await tester.pump();
  }
}

// ---------------------------------------------------------------------------
// The platform channel recorder (S-33703, S-33705, S-33707)
// ---------------------------------------------------------------------------

/// One platform call the mock channel saw: the method, the arguments, and the
/// fake-clock offset it fired at.
class _PlatformTap {
  _PlatformTap(this.method, this.arguments, this.elapsedMs);

  final String method;
  final Object? arguments;
  final int elapsedMs;
}

/// The exact pattern a cue is owed: (method, arguments, offset in ms).
typedef _Pattern = List<(String, Object?, int)>;

/// `HapticFeedback.vibrate` — every impact arrives under this method name.
const String _vibrateMethod = 'HapticFeedback.vibrate';

const String _heavy = 'HapticFeedbackType.heavyImpact';
const String _light = 'HapticFeedbackType.lightImpact';
const String _medium = 'HapticFeedbackType.mediumImpact';
const String _selection = 'HapticFeedbackType.selectionClick';

/// The bare vibration (`HapticFeedback.vibrate()`): no type argument at all.
const Object? _bareVibrate = null;

/// The pattern table of plan 337, D-33703.
const _patternLogged = <(String, Object?, int)>[
  (_vibrateMethod, _heavy, 0),
  (_vibrateMethod, _light, 80),
];
const _patternRecord = <(String, Object?, int)>[
  (_vibrateMethod, _bareVibrate, 0),
  (_vibrateMethod, _heavy, 120),
];
const _patternNext = <(String, Object?, int)>[(_vibrateMethod, _selection, 0)];
const _patternFinished = <(String, Object?, int)>[
  (_vibrateMethod, _heavy, 0),
  (_vibrateMethod, _heavy, 100),
];
const _patternRoundEnd = <(String, Object?, int)>[
  (_vibrateMethod, _medium, 0),
  (_vibrateMethod, _medium, 150),
  (_vibrateMethod, _medium, 300),
];
const _patternHoldEnd = <(String, Object?, int)>[
  (_vibrateMethod, _heavy, 0),
  (_vibrateMethod, _heavy, 200),
];
const _patternTargetReached = <(String, Object?, int)>[
  (_vibrateMethod, _bareVibrate, 0),
];

/// Captures the platform channel's haptic calls with the fake-clock offset
/// each fired at.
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

  /// Drops the recorded calls and restarts the offsets, so the next act is
  /// measured from its own zero.
  void clear() {
    calls.clear();
    _elapsedMs = 0;
  }

  _Pattern get pattern => [
    for (final call in calls) (call.method, call.arguments, call.elapsedMs),
  ];
}

/// The instant a milestone is owed at, unlike any default in the code.
final DateTime _milestoneAt = DateTime.utc(2026, 11, 27, 17, 33, 7);

void main() {
  group('S-33701 the log cue rule', () {
    testWidgets('a normal set plays the logged cue, never the record cue', (
      tester,
    ) async {
      final rig = await _LoggingRig.create(bestsFrame: _highFrame);
      await rig.pump(tester);

      await rig.tapLog(tester);

      expect(rig.haptics.logged, 1);
      expect(rig.haptics.records, 0);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('two normal logs in a row play two logged cues', (tester) async {
      final rig = await _LoggingRig.create(bestsFrame: _highFrame);
      await rig.pump(tester);

      await rig.tapLog(tester);
      await rig.tapLog(tester);

      expect(rig.haptics.logged, 2);
      expect(rig.haptics.records, 0);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a set that beats the standing best plays the record cue and '
        'no logged cue', (tester) async {
      final rig = await _LoggingRig.create(bestsFrame: _lowFrame);
      await rig.pump(tester);

      await rig.tapLog(tester);

      expect(rig.haptics.records, 1);
      expect(rig.haptics.logged, 0, reason: 'never both (plan 337, D-33702)');
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('S-33702 which taps play', () {
    testWidgets('the rest screen\'s Next plays one Next cue and moves on', (
      tester,
    ) async {
      final clock = _Clock(DateTime.utc(2026, 11, 27, 15, 41));
      final store = InMemoryWatchSessionStore();
      final engine = WatchSessionEngine(store, clock: clock.call);
      await engine.createSession(
        modality: 'resistance_lifting',
        exercises: [_slot('sx-rest', ['reps', 'sets', 'load'])],
      );
      final surface = WatchLoggingState(engine: engine, clock: clock.call);
      await surface.log();
      var movedOn = 0;
      final haptics = _Haptics();

      await tester.pumpWidget(
        MaterialApp(
          home: WatchRestScreen(
            state: surface,
            onNext: () => movedOn++,
            haptics: haptics,
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.text('Next'));
      await tester.pump();
      await tester.pump();

      expect(haptics.nexts, 1, reason: 'exactly once per tap');
      expect(movedOn, 1);
      expect(haptics.finishes, 0);
      await tester.pump(const Duration(seconds: 1));
      // Dispose the screen so its ticker does not outlive the test.
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the menu\'s Finish confirmed plays one Finish cue', (
      tester,
    ) async {
      final rig = _MenuRig();
      await rig.seed(withLoggedSet: true);
      final haptics = _Haptics();
      await rig.pump(tester, haptics);

      await rig.tapEnd(tester);
      expect(find.text(WatchMenuCopy.confirmTitle), findsOneWidget);

      await tester.tap(find.text(WatchMenuCopy.confirmFinish));
      await tester.pump();
      await tester.pump();

      expect(haptics.finishes, 1);
      expect(rig.engine.session!.status, WatchSessionStatus.completed);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('cancelling the Finish question plays nothing', (tester) async {
      final rig = _MenuRig();
      await rig.seed(withLoggedSet: true);
      final haptics = _Haptics();
      await rig.pump(tester, haptics);

      await rig.tapEnd(tester);
      await tester.tap(find.text(WatchMenuCopy.confirmCancel));
      await tester.pump();
      await tester.pump();

      expect(haptics.finishes, 0);
      expect(rig.engine.session!.status, WatchSessionStatus.active);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('End with nothing logged asks Discard and plays nothing', (
      tester,
    ) async {
      final rig = _MenuRig();
      await rig.seed(withLoggedSet: false);
      final haptics = _Haptics();
      await rig.pump(tester, haptics);

      await rig.tapEnd(tester);
      expect(find.text(WatchMenuCopy.discardConfirmTitle), findsOneWidget);

      await tester.tap(find.text(WatchMenuCopy.discardConfirmDiscard));
      await tester.pump();
      await tester.pump();

      expect(haptics.finishes, 0, reason: 'a Discard is silent');
      expect(rig.engine.session!.status, WatchSessionStatus.abandoned);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the Discard row plays nothing', (tester) async {
      final rig = _MenuRig();
      await rig.seed(withLoggedSet: true);
      final haptics = _Haptics();
      await rig.pump(tester, haptics);

      await rig.tapDiscardRow(tester);
      expect(find.text(WatchMenuCopy.discardConfirmTitle), findsOneWidget);

      await tester.tap(find.text(WatchMenuCopy.discardConfirmDiscard));
      await tester.pump();
      await tester.pump();

      expect(haptics.finishes, 0);
      expect(rig.engine.session!.status, WatchSessionStatus.abandoned);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('S-33703, S-33705 and S-33707 the platform patterns', () {
    testWidgets('S-33703 round, hold and elapsed ends play three different '
        'patterns, each its own', (tester) async {
      final recorder = _PlatformRecorder(tester);
      recorder.install();
      addTearDown(recorder.uninstall);
      const haptics = SystemWatchHaptics();

      haptics.play(
        WatchTimerMilestone(kind: WatchTimerKind.round, at: _milestoneAt),
      );
      await tester.pump();
      await recorder.advance(const Duration(milliseconds: 150));
      await recorder.advance(const Duration(milliseconds: 150));
      await recorder.advance(const Duration(seconds: 2));
      final round = recorder.pattern;
      recorder.clear();

      haptics.play(
        WatchTimerMilestone(kind: WatchTimerKind.hold, at: _milestoneAt),
      );
      await tester.pump();
      await recorder.advance(const Duration(milliseconds: 200));
      await recorder.advance(const Duration(seconds: 2));
      final hold = recorder.pattern;
      recorder.clear();

      haptics.play(
        WatchTimerMilestone(kind: WatchTimerKind.elapsed, at: _milestoneAt),
      );
      await tester.pump();
      await recorder.advance(const Duration(seconds: 2));
      final elapsed = recorder.pattern;

      expect(round, _patternRoundEnd);
      expect(hold, _patternHoldEnd);
      expect(elapsed, _patternTargetReached);
      expect(round, isNot(hold));
      expect(hold, isNot(elapsed));
      expect(round, isNot(elapsed));
    });

    testWidgets('S-33703 an unknown kind plays one medium impact', (
      tester,
    ) async {
      final recorder = _PlatformRecorder(tester);
      recorder.install();
      addTearDown(recorder.uninstall);

      const SystemWatchHaptics().play(
        WatchTimerMilestone(kind: 'weird-kind-337', at: _milestoneAt),
      );
      await tester.pump();
      await recorder.advance(const Duration(seconds: 2));

      expect(recorder.pattern, [(_vibrateMethod, _medium, 0)]);
    });

    testWidgets('S-33705 the rest ping is seven light taps 100 ms apart', (
      tester,
    ) async {
      final recorder = _PlatformRecorder(tester);
      recorder.install();
      addTearDown(recorder.uninstall);

      const SystemWatchHaptics().playRestPing();
      await tester.pump();
      expect(
        recorder.pattern,
        [(_vibrateMethod, _light, 0)],
        reason: 'nothing is played before the first tap',
      );

      for (
        var tap = 1;
        tap < SystemWatchHaptics.restPingTaps;
        tap += 1
      ) {
        await recorder.advance(
          const Duration(milliseconds: SystemWatchHaptics.restPingSpacingMs),
        );
      }
      expect(recorder.pattern, [
        for (var tap = 0; tap < 7; tap++)
          (_vibrateMethod, _light, tap * 100),
      ]);

      await recorder.advance(const Duration(seconds: 2));
      expect(recorder.pattern, hasLength(7), reason: 'nothing after the last');
    });

    testWidgets('S-33707 logged = heavy@0, light@80', (tester) async {
      final recorder = _PlatformRecorder(tester);
      recorder.install();
      addTearDown(recorder.uninstall);

      const SystemWatchHaptics().playLogged();
      await tester.pump();
      await recorder.advance(const Duration(milliseconds: 80));
      await recorder.advance(const Duration(seconds: 2));

      expect(recorder.pattern, _patternLogged);
    });

    testWidgets('S-33707 record = vibrate@0, heavy@120', (tester) async {
      final recorder = _PlatformRecorder(tester);
      recorder.install();
      addTearDown(recorder.uninstall);

      const SystemWatchHaptics().playPersonalRecord();
      await tester.pump();
      await recorder.advance(const Duration(milliseconds: 120));
      await recorder.advance(const Duration(seconds: 2));

      expect(recorder.pattern, _patternRecord);
    });

    testWidgets('S-33707 next = selectionClick@0', (tester) async {
      final recorder = _PlatformRecorder(tester);
      recorder.install();
      addTearDown(recorder.uninstall);

      const SystemWatchHaptics().playNext();
      await tester.pump();
      await recorder.advance(const Duration(seconds: 2));

      expect(recorder.pattern, _patternNext);
    });

    testWidgets('S-33707 finished = heavy@0, heavy@100', (tester) async {
      final recorder = _PlatformRecorder(tester);
      recorder.install();
      addTearDown(recorder.uninstall);

      const SystemWatchHaptics().playFinished();
      await tester.pump();
      await recorder.advance(const Duration(milliseconds: 100));
      await recorder.advance(const Duration(seconds: 2));

      expect(recorder.pattern, _patternFinished);
    });

    testWidgets('S-33707 round end = medium@0, @150, @300', (tester) async {
      final recorder = _PlatformRecorder(tester);
      recorder.install();
      addTearDown(recorder.uninstall);

      const SystemWatchHaptics().play(
        WatchTimerMilestone(kind: WatchTimerKind.round, at: _milestoneAt),
      );
      await tester.pump();
      await recorder.advance(const Duration(milliseconds: 150));
      await recorder.advance(const Duration(milliseconds: 150));
      await recorder.advance(const Duration(seconds: 2));

      expect(recorder.pattern, _patternRoundEnd);
    });

    testWidgets('S-33707 hold end = heavy@0, @200', (tester) async {
      final recorder = _PlatformRecorder(tester);
      recorder.install();
      addTearDown(recorder.uninstall);

      const SystemWatchHaptics().play(
        WatchTimerMilestone(kind: WatchTimerKind.hold, at: _milestoneAt),
      );
      await tester.pump();
      await recorder.advance(const Duration(milliseconds: 200));
      await recorder.advance(const Duration(seconds: 2));

      expect(recorder.pattern, _patternHoldEnd);
    });

    testWidgets('S-33707 target reached = vibrate@0', (tester) async {
      final recorder = _PlatformRecorder(tester);
      recorder.install();
      addTearDown(recorder.uninstall);

      const SystemWatchHaptics().play(
        WatchTimerMilestone(kind: WatchTimerKind.elapsed, at: _milestoneAt),
      );
      await tester.pump();
      await recorder.advance(const Duration(seconds: 2));

      expect(recorder.pattern, _patternTargetReached);
    });
  });

  group('S-33704 the countdown key', () {
    test('a countdown is announced once; the same-start row is not; the next '
        'round is', () async {
      final clock = _Clock(DateTime.utc(2026, 11, 27, 17, 0, 0));
      final store = InMemoryWatchSessionStore();
      final engine = WatchSessionEngine(
        store,
        clock: clock.call,
        idFactory: () => 'rec-337-${++_entryIds}',
      );
      await engine.createSession(
        modality: 'resistance_lifting',
        exercises: [_slot('sx-33704', ['reps', 'sets', 'load'])],
      );

      await engine.startTimer(WatchTimerKind.round, plannedDurationMs: 60000);
      final firstRow = engine.timerFor(WatchTimerKind.round)!;
      final haptics = WatchTimerHaptics(engine);

      clock.advance(const Duration(seconds: 60));
      expect(
        haptics.poll(clock.now),
        hasLength(1),
        reason: 'the first poll announces it',
      );
      expect(
        haptics.poll(clock.now),
        isEmpty,
        reason: 'the second poll announces nothing',
      );

      // Ending the countdown writes a NEW row with the SAME start
      // (plan 337, D-33704).
      await engine.stopTimer(kind: WatchTimerKind.round);
      final stopped = engine.timerFor(WatchTimerKind.round)!;
      expect(stopped.recordId, isNot(firstRow.recordId), reason: 'a new row');
      expect(stopped.startedAt, firstRow.startedAt, reason: 'the same start');
      expect(haptics.poll(clock.now), isEmpty);

      // A rebuilt haptics over the SAME engine still announces nothing: the
      // set of announced keys lives on the engine.
      expect(WatchTimerHaptics(engine).poll(clock.now), isEmpty);

      // The next round's countdown starts at a new instant: it is announced.
      clock.advance(const Duration(seconds: 3));
      await engine.startTimer(WatchTimerKind.round, plannedDurationMs: 60000);
      clock.advance(const Duration(seconds: 60));
      expect(haptics.poll(clock.now), hasLength(1));
    });

    test('the key is the session, the kind and the start', () {
      final t0 = DateTime.utc(2026, 11, 27, 17, 0, 0);
      WatchTimerRecord row({
        required String sessionId,
        required String kind,
        required DateTime startedAt,
      }) => WatchTimerRecord(
        recordId: 'rec-33704',
        sessionId: sessionId,
        recordedAt: t0,
        kind: kind,
        startedAt: startedAt,
      );

      final same = (
        sessionId: 'session-33704',
        kind: WatchTimerKind.round,
        startedAt: t0,
      );
      String keyOf({
        required String sessionId,
        required String kind,
        required DateTime startedAt,
      }) => WatchTimerHaptics.countdownKey(
        row(sessionId: sessionId, kind: kind, startedAt: startedAt),
      );

      expect(
        keyOf(sessionId: same.sessionId, kind: same.kind, startedAt: same.startedAt),
        keyOf(sessionId: same.sessionId, kind: same.kind, startedAt: same.startedAt),
        reason: 'the same countdown, the same key',
      );
      expect(
        keyOf(sessionId: same.sessionId, kind: same.kind, startedAt: same.startedAt),
        isNot(
          keyOf(
            sessionId: same.sessionId,
            kind: same.kind,
            startedAt: same.startedAt.add(const Duration(milliseconds: 1)),
          ),
        ),
        reason: 'one millisecond is a different countdown',
      );
      expect(
        keyOf(sessionId: same.sessionId, kind: same.kind, startedAt: same.startedAt),
        isNot(
          keyOf(
            sessionId: same.sessionId,
            kind: WatchTimerKind.hold,
            startedAt: same.startedAt,
          ),
        ),
        reason: 'another kind is a different countdown',
      );
      expect(
        keyOf(sessionId: same.sessionId, kind: same.kind, startedAt: same.startedAt),
        isNot(
          keyOf(
            sessionId: 'session-33705',
            kind: same.kind,
            startedAt: same.startedAt,
          ),
        ),
        reason: 'another session is a different countdown',
      );
    });
  });

  group('S-33706 the nutrition log cue', () {
    testWidgets('a logged food plays the logged cue once', (tester) async {
      final rig = await _NutritionRig.create();
      await rig.pump(tester);

      await tester.tap(find.text('Oatmeal'));
      await tester.pump();
      await tester.tap(find.byKey(WatchNutritionScreen.logKey));
      await tester.pump();

      expect(rig.haptics.logged, 1);
      expect(rig.haptics.records, 0);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a log attempted with nothing selected plays nothing', (
      tester,
    ) async {
      final rig = await _NutritionRig.create();
      await rig.pump(tester);

      expect(
        find.byKey(WatchNutritionScreen.logKey),
        findsNothing,
        reason: 'with nothing selected there is no Log to attempt',
      );
      expect(rig.haptics.logged, 0);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('S-33708 Start is silent', () {
    testWidgets('Start on a timed effort plays nothing; Log plays one cue', (
      tester,
    ) async {
      final rig = await _TimedRig.create();
      await rig.pump(tester);
      expect(find.widgetWithText(FilledButton, 'Start'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Start'));
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }

      expect(rig.haptics.logged, 0);
      expect(rig.haptics.records, 0);
      expect(rig.haptics.nexts, 0);
      expect(rig.haptics.finishes, 0);
      expect(rig.haptics.plays, isEmpty, reason: 'no milestone either');
      expect(rig.haptics.pings, 0);

      await tester.tap(find.widgetWithText(FilledButton, 'Log'));
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }

      expect(rig.haptics.logged, 1, reason: 'exactly one cue');
      expect(rig.haptics.records, 0);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('S-33709 the shell defaults', () {
    String collapsed(String path) =>
        File(path).readAsStringSync().replaceAll(RegExp(r'\s+'), ' ');

    test('every cue-bearing screen defaults to the platform haptics', () {
      for (final path in const [
        'lib/watch/logging/watch_logging_screen.dart',
        'lib/watch/logging/watch_rest_screen.dart',
        'lib/watch/logging/watch_menu_screen.dart',
        'lib/watch/nutrition/watch_nutrition_screen.dart',
      ]) {
        expect(
          collapsed(path),
          contains('this.haptics = const SystemWatchHaptics()'),
          reason: '$path must default to the platform channel',
        );
      }
    });

    test('the nutrition log plays the cue after the log lands', () {
      expect(
        collapsed('lib/watch/nutrition/watch_nutrition_screen.dart'),
        contains('await _state.logSelected(); widget.haptics.playLogged();'),
        reason: 'the order matters: the log, then the tap',
      );
    });
  });
}
