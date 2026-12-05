// The Wear logging screen's work clock (plan 330b): the one button reads Start
// and then Log for a run, a hold and a period, the big readout replaces the
// value rows, the header names the period, and Finish logs a running effort
// first. Apple's twin is `WatchLoggingView.swift` 187-260 and `WatchMenu.swift`
// 254-285; the state half is `test/wear_work_clock_test.dart` (plan 330a).
//
// Plan: `docs/plans/2026-11-27-330-wear-work-clock-plan/2026-11-27-330-wear-work-clock-plan.md`.
//   S-33021 the button reads Start then Log on a timed, a hold and a period; a
//           set always reads Log
//   S-33022 Start starts the stored clock and plays no haptic; Log saves the
//           window and returns the button to Start
//   S-33023 the readout: 0:00 (a period its length) before Start, counting per
//           second, h:mm:ss past an hour
//   S-33024 the value rows: gone for a run and a running period, a hold keeps
//           Extra load, a period shows its length before Start, a set keeps both
//   S-33025 the period line, and the small "left" line gone behind the readout
//   S-33026 both layouts keep readout, button and header on screen at 227/192 dp
//   S-33028 the roomy layout (800 dp) carries the readout and the period line,
//           the readout in tabular figures
//   S-33027 the menu: Finish logs a running clock first, without one finishes
//           as before, a wrist clock locks the menu
//
// Mock-first, plain explicit pumps: the screen owns a 1 s periodic timer, so
// `pumpAndSettle` is never used.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omnitrain/watch/logging/watch_effort_rating_state.dart';
import 'package:omnitrain/watch/logging/watch_logging_screen.dart';
import 'package:omnitrain/watch/logging/watch_logging_state.dart';
import 'package:omnitrain/watch/logging/watch_menu_state.dart';
import 'package:omnitrain/watch/logging/watch_timer_haptics.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_records.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/start/watch_phone_preferences.dart';
import 'package:omnitrain/watch/start/watch_session_start_paths.dart';

class _Clock {
  _Clock(this.now);

  DateTime now;

  DateTime call() => now;

  void advance(Duration delta) => now = now.add(delta);
}

class _Haptics implements WatchHaptics {
  final List<WatchTimerMilestone> plays = [];
  int pings = 0;
  int records = 0;

  @override
  void play(WatchTimerMilestone milestone) => plays.add(milestone);

  @override
  void playRestPing() => pings++;

  @override
  void playPersonalRecord() => records++;

  int logged = 0;
  int nexts = 0;
  int finishes = 0;

  @override
  void playLogged() => logged++;

  @override
  void playNext() => nexts++;

  @override
  void playFinished() => finishes++;

  @override
  void playDetent() {}
}

/// The three work kinds and a set, as the phone writes their slots.
class _Kind {
  const _Kind(this.name, this.capabilities, {this.modality, this.extra = const {}});

  final String name;
  final List<String> capabilities;
  final String? modality;
  final Map<String, Object?> extra;
}

const _timed = _Kind('timed', ['time', 'distance'], modality: 'cardio_endurance');
const _hold = _Kind('drill', ['hold', 'load'], modality: 'isometric_stretching');
const _round = _Kind(
  'round',
  ['rounds'],
  modality: 'sports',
  extra: {'roundDurationSecs': 90},
);
const _set = _Kind('set', ['reps', 'sets', 'load'], modality: 'resistance_lifting');

class _Rig {
  _Rig._(this.store, this.engine, this.clock, this.state, this.haptics);

  final InMemoryWatchSessionStore store;
  final WatchSessionEngine engine;
  final _Clock clock;
  final WatchLoggingState state;
  final _Haptics haptics;

  static Future<_Rig> create(_Kind kind) async {
    final clock = _Clock(DateTime.utc(2026, 11, 28, 9));
    final store = InMemoryWatchSessionStore();
    final engine = WatchSessionEngine(store, clock: clock.call);
    await engine.createSession(
      modality: kind.modality,
      exercises: <Map<String, Object?>>[
        <String, Object?>{
          'sessionExerciseId': 'sx-${kind.name}',
          'exerciseId': 'ex-${kind.name}',
          'name': 'Slot ${kind.name}',
          'capabilities': kind.capabilities,
          'effortKind': kind.name,
          ...kind.extra,
        },
      ],
    );
    final state = WatchLoggingState(engine: engine, clock: clock.call);
    return _Rig._(store, engine, clock, state, _Haptics());
  }

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: WatchLoggingScreen(state: state, haptics: haptics),
      ),
    );
    await tester.pump();
  }

  /// One second of the wall clock, as the screen's own ticker sees it.
  Future<void> tick(WidgetTester tester, Duration by) async {
    clock.advance(by);
    await tester.pump(const Duration(seconds: 1));
  }

  Iterable<WatchObservationRecord> get efforts => engine.entries.where(
    (entry) => WatchObservationKind.efforts.contains(entry.kind),
  );
}

void _setView(WidgetTester tester, double size) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = Size(size, size);
  addTearDown(tester.view.reset);
}

Finder _button(String title) => find.widgetWithText(FilledButton, title);

Future<void> _tap(WidgetTester tester, String title) async {
  await tester.tap(_button(title));
  for (var i = 0; i < 4; i++) {
    await tester.pump();
  }
}

void main() {
  group('S-33021 the button reads Start then Log', () {
    for (final kind in [_timed, _hold, _round]) {
      testWidgets('S-33021 ${kind.name}: Start, then Log', (tester) async {
        _setView(tester, 227);
        final rig = await _Rig.create(kind);
        await rig.pump(tester);

        expect(_button('Start'), findsOneWidget);
        expect(_button('Log'), findsNothing);

        await _tap(tester, 'Start');

        expect(_button('Log'), findsOneWidget);
        expect(_button('Start'), findsNothing);
      });
    }

    testWidgets('S-33021 set: always Log', (tester) async {
      _setView(tester, 227);
      final rig = await _Rig.create(_set);
      await rig.pump(tester);

      expect(_button('Log'), findsOneWidget);
      expect(_button('Start'), findsNothing);
    });
  });

  group('S-33022 Start starts the clock silently, Log saves the window', () {
    testWidgets('S-33022 a run: Start stores the clock, no haptic', (
      tester,
    ) async {
      _setView(tester, 227);
      final rig = await _Rig.create(_timed);
      await rig.pump(tester);

      await _tap(tester, 'Start');

      final timer = rig.engine.timerFor(WatchTimerKind.elapsed)!;
      expect(timer.state, WatchTimerState.running);
      expect(timer.startedAt, DateTime.utc(2026, 11, 28, 9));
      expect(rig.efforts, isEmpty, reason: 'Start logs nothing');
      expect(rig.haptics.plays, isEmpty);
      expect(rig.haptics.pings, 0);
      expect(rig.haptics.records, 0);
    });

    testWidgets('S-33022 a run: Log saves one timed effort, Start returns', (
      tester,
    ) async {
      _setView(tester, 227);
      final rig = await _Rig.create(_timed);
      await rig.pump(tester);
      await _tap(tester, 'Start');
      await rig.tick(tester, const Duration(minutes: 12, seconds: 34));

      await _tap(tester, 'Log');

      final saved = rig.efforts.toList();
      expect(saved, hasLength(1));
      expect(saved.single.payload['kind'], 'timed');
      expect(
        rig.engine.timerFor(WatchTimerKind.elapsed)!.state,
        WatchTimerState.stopped,
        reason: 'Log stops the work clock',
      );
      expect(_button('Start'), findsOneWidget);
      expect(_button('Log'), findsNothing);
    });

    testWidgets('S-33022 a hold: Log saves one hold effort', (tester) async {
      _setView(tester, 227);
      final rig = await _Rig.create(_hold);
      await rig.pump(tester);
      await _tap(tester, 'Start');
      await rig.tick(tester, const Duration(seconds: 45));

      await _tap(tester, 'Log');

      expect(rig.efforts.single.payload['kind'], 'hold');
      expect(_button('Start'), findsOneWidget);
    });
  });

  group('S-33023 the readout', () {
    testWidgets('S-33023 a run reads 0:00, counts up, then h:mm:ss', (
      tester,
    ) async {
      _setView(tester, 227);
      final rig = await _Rig.create(_timed);
      await rig.pump(tester);

      expect(find.text('0:00'), findsOneWidget);

      await _tap(tester, 'Start');
      await rig.tick(tester, const Duration(seconds: 65));
      expect(find.text('1:05'), findsOneWidget);

      await rig.tick(tester, const Duration(hours: 1));
      expect(find.text('1:01:05'), findsOneWidget);
    });

    testWidgets('S-33023 a period shows its length, then counts down', (
      tester,
    ) async {
      _setView(tester, 227);
      final rig = await _Rig.create(_round);
      await rig.pump(tester);

      // The readout and the length row both print the preset before Start.
      expect(find.text('1:30'), findsNWidgets(2), reason: 'the slot length');

      await _tap(tester, 'Start');
      await rig.tick(tester, const Duration(seconds: 20));
      expect(find.text('1:10'), findsOneWidget);
    });

    testWidgets('S-33023 a screen reader reads the readout as its clock', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      _setView(tester, 227);
      final rig = await _Rig.create(_timed);
      await rig.pump(tester);

      expect(find.bySemanticsLabel('0:00'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('S-33023 a set has no readout', (tester) async {
      _setView(tester, 227);
      final rig = await _Rig.create(_set);
      await rig.pump(tester);

      expect(find.text('0:00'), findsNothing);
    });
  });

  group('S-33024 the value rows', () {
    testWidgets('S-33024 a run has no rows, before or after Start', (
      tester,
    ) async {
      _setView(tester, 227);
      final rig = await _Rig.create(_timed);
      await rig.pump(tester);

      expect(find.byIcon(Icons.add), findsNothing);

      await _tap(tester, 'Start');
      expect(find.byIcon(Icons.add), findsNothing);
    });

    testWidgets('S-33024 a hold keeps only its Extra load row', (tester) async {
      _setView(tester, 227);
      final rig = await _Rig.create(_hold);
      await rig.pump(tester);

      expect(rig.state.fields, hasLength(1));
      expect(find.byIcon(Icons.add), findsOneWidget);

      await _tap(tester, 'Start');
      expect(find.byIcon(Icons.add), findsOneWidget);
    });

    testWidgets('S-33024 a period shows its length row only before Start', (
      tester,
    ) async {
      _setView(tester, 227);
      final rig = await _Rig.create(_round);
      await rig.pump(tester);

      expect(find.byIcon(Icons.add), findsOneWidget);

      await _tap(tester, 'Start');
      expect(find.byIcon(Icons.add), findsNothing);
    });

    testWidgets('S-33024 a set keeps both of its rows', (tester) async {
      _setView(tester, 227);
      final rig = await _Rig.create(_set);
      await rig.pump(tester);

      expect(find.byIcon(Icons.add), findsNWidgets(2));
    });
  });

  group('S-33025 the period line and the small left line', () {
    testWidgets('S-33025 the header names the next period', (tester) async {
      _setView(tester, 227);
      final rig = await _Rig.create(_round);
      await rig.pump(tester);

      final period = rig.state.periodLine!;
      expect(period, endsWith(' 1'));
      expect(find.textContaining(period), findsOneWidget);

      await _tap(tester, 'Start');
      await rig.tick(tester, const Duration(seconds: 30));
      await _tap(tester, 'Log');

      expect(rig.state.periodLine, endsWith(' 2'));
      expect(find.textContaining(rig.state.periodLine!), findsOneWidget);
    });

    testWidgets('S-33025 a run has no period line', (tester) async {
      _setView(tester, 227);
      final rig = await _Rig.create(_timed);
      await rig.pump(tester);

      expect(rig.state.periodLine, isNull);
    });

    testWidgets('S-33025 the "left" line is gone behind the readout', (
      tester,
    ) async {
      _setView(tester, 227);
      final rig = await _Rig.create(_round);
      await rig.pump(tester);
      await _tap(tester, 'Start');
      await rig.tick(tester, const Duration(seconds: 10));

      expect(find.textContaining('left'), findsNothing);
      expect(find.text('1:20'), findsOneWidget);
    });

    testWidgets('S-33025 a set keeps the "left" line for a running countdown', (
      tester,
    ) async {
      _setView(tester, 227);
      final rig = await _Rig.create(_set);
      await rig.engine.startTimer(
        WatchTimerKind.round,
        plannedDurationMs: 60000,
      );
      await rig.pump(tester);

      expect(find.textContaining('1:00 left'), findsOneWidget);
    });
  });

  group('S-33026 both layouts keep readout, button and header on screen', () {
    for (final size in const [227.0, 192.0]) {
      for (final kind in [_timed, _hold, _round]) {
        for (final running in const [false, true]) {
          testWidgets(
            'S-33026 ${kind.name} at ${size.round()} dp '
            '${running ? 'running' : 'before Start'}',
            (tester) async {
              _setView(tester, size);
              final rig = await _Rig.create(kind);
              await rig.pump(tester);
              if (running) {
                await _tap(tester, 'Start');
                await rig.tick(tester, const Duration(seconds: 5));
              }

              expect(tester.takeException(), isNull);
              final view = Offset.zero & Size(size, size);
              final button = tester.getRect(
                find.byType(FilledButton).first,
              );
              expect(view.contains(button.topLeft), isTrue);
              expect(view.contains(button.bottomRight), isTrue);

              // The readout is first in the tree: before Start a period's
              // length row prints the same text below it.
              final readout = tester.getRect(
                find.text(rig.state.workReadout!).first,
              );
              expect(view.contains(readout.topLeft), isTrue);
              expect(view.contains(readout.bottomRight), isTrue);
              expect(
                readout.overlaps(button),
                isFalse,
                reason: 'the readout sits above the button',
              );

              final name = tester.getRect(find.text('Slot ${kind.name}'));
              expect(view.contains(name.topLeft), isTrue);
              expect(name.bottom, lessThan(readout.top));
            },
          );
        }
      }
    }
  });

  group('S-33028 the roomy layout (not under 260 dp) carries the clock too', () {
    testWidgets('S-33028 a run shows its readout between header and button', (
      tester,
    ) async {
      final rig = await _Rig.create(_timed);
      await rig.pump(tester);

      expect(find.byType(Scaffold), findsOneWidget);
      final readout = tester.getRect(find.text('0:00'));
      final button = tester.getRect(_button('Start'));
      expect(readout.bottom, lessThan(button.top));
      await _tap(tester, 'Start');
      await rig.tick(tester, const Duration(seconds: 65));
      expect(find.text('1:05'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('S-33028 a period shows its period line under the name', (
      tester,
    ) async {
      final rig = await _Rig.create(_round);
      await rig.pump(tester);

      final period = find.text(rig.state.periodLine!);
      expect(period, findsOneWidget, reason: 'its own line, not merged');
      expect(
        tester.getRect(period).top,
        greaterThanOrEqualTo(tester.getRect(find.text('Slot round')).bottom),
      );
    });

    testWidgets('S-33028 the readout is set in tabular figures', (tester) async {
      final rig = await _Rig.create(_timed);
      await rig.pump(tester);

      final style = tester.widget<Text>(find.text('0:00')).style!;
      expect(style.fontFeatures, contains(const FontFeature.tabularFigures()));
    });
  });

  group('S-33027 the menu', () {
    Future<(_Rig, WatchMenuState)> menuOver(_Kind kind) async {
      final rig = await _Rig.create(kind);
      final paths = WatchSessionStartPaths(
        engine: rig.engine,
        store: rig.store,
        clock: rig.clock.call,
      );
      return (
        rig,
        WatchMenuState(engine: rig.engine, paths: paths, logging: rig.state),
      );
    }

    test('S-33027 Finish with a running clock logs the effort first', () async {
      final (rig, menu) = await menuOver(_timed);
      await rig.state.startWork();
      rig.clock.advance(const Duration(minutes: 20));

      expect(menu.hasRunningEffort, isTrue);
      expect(menu.hasWorkToSave, isTrue);
      expect(menu.isLocked, isTrue, reason: 'a wrist clock locks the menu');

      await menu.finish();

      final saved = rig.efforts.toList();
      expect(saved, hasLength(1));
      expect(saved.single.payload['kind'], 'timed');
      expect(rig.engine.session!.status, WatchSessionStatus.completed);
    });

    test('S-33027 Finish without a running clock logs nothing extra', () async {
      final (rig, menu) = await menuOver(_set);
      await rig.state.log();
      expect(rig.efforts, hasLength(1));

      expect(menu.hasRunningEffort, isFalse);
      await menu.finish();

      expect(rig.efforts, hasLength(1));
      expect(rig.engine.session!.status, WatchSessionStatus.completed);
    });

    test('S-33027 Finish with nothing to save still discards', () async {
      final (rig, menu) = await menuOver(_timed);

      expect(menu.hasRunningEffort, isFalse);
      await menu.finish();

      expect(rig.efforts, isEmpty);
      expect(rig.engine.session!.status, WatchSessionStatus.abandoned);
    });

    test('S-33027 with the rating on, the running effort is logged first so '
        'the rating is owed', () async {
      final (rig, _) = await menuOver(_timed);
      final paths = WatchSessionStartPaths(
        engine: rig.engine,
        store: rig.store,
        clock: rig.clock.call,
      );
      final preferences = WatchPhonePreferences(store: rig.store);
      await preferences.applyPreferencesDown({
        'protocolVersion': 1,
        'messageId': 'msg-prefs',
        'type': 'preferences_down',
        'origin': 'phone',
        'sentAt': '2026-11-28T08:00:00Z',
        'payload': {
          'generatedAt': '2026-11-28T08:00:00Z',
          'effortRatingPrompt': true,
          'restPingSeconds': 90,
        },
      });
      final rating = WatchEffortRatingState(
        engine: rig.engine,
        store: rig.store,
        preferences: preferences,
        clock: rig.clock.call,
      );
      final menu = WatchMenuState(
        engine: rig.engine,
        paths: paths,
        rating: rating,
        logging: rig.state,
      );
      await rig.state.startWork();
      rig.clock.advance(const Duration(minutes: 5));

      await menu.finish();

      expect(rig.efforts, hasLength(1));
      expect(
        rating.isPromptOwed,
        isTrue,
        reason: 'the run was logged before the rating decided it was owed',
      );
    });

    test('S-33027 a menu built without the surface never logs', () async {
      final rig = await _Rig.create(_timed);
      final paths = WatchSessionStartPaths(
        engine: rig.engine,
        store: rig.store,
        clock: rig.clock.call,
      );
      final menu = WatchMenuState(engine: rig.engine, paths: paths);
      await rig.state.startWork();

      expect(menu.hasRunningEffort, isFalse);
      expect(menu.isLocked, isTrue);
    });
  });
}
