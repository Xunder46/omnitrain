// The Wear shell's Start surface and the phone's reachability (plan 322,
// S-32202).
//
// Scenario mapping:
//   S-32202  a cold start that has heard nothing says nothing
//   S-32202  the first answer shows its line
//   S-32202  a change redraws the idle Start screen (no ticker, plan 281)
//   S-32202  the reachability log line is still one per change
//
// Mock-first: an in-memory store, mock channels and never a real
// `Future.delayed` inside `testWidgets` (FakeAsync would hang on it). The
// shell's transport reads the pairing once on boot, so the mocked `status`
// method answers from a flag; a throw leaves the answer unknown (the
// transport swallows a failed read). No running session here, so the Start
// surface shows and the shell owns no ticker.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain_watch_link/omnitrain_watch_link.dart';

import 'package:omnitrain/core/services/diagnostics_log.dart';
import 'package:omnitrain/core/services/diagnostics_storage.dart';
import 'package:omnitrain/watch/app/wear_app.dart';
import 'package:omnitrain/watch/app/wear_watch_transport.dart';
import 'package:omnitrain/watch/nutrition/watch_nutrition_state.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/start/watch_phone_status.dart';
import 'package:omnitrain/watch/start/watch_session_start_paths.dart';
import 'package:omnitrain/watch/start/watch_start_screen.dart';
import 'package:omnitrain/watch/start/watch_sync_orchestrator.dart';
import 'package:omnitrain/watch/start/watch_sync_progress.dart';

const MethodChannel _methods = MethodChannel('omnitrain/watch_link/methods');
const EventChannel _events = EventChannel('omnitrain/watch_link/events');

TestDefaultBinaryMessenger get _messenger =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

bool _reachable = false;

/// The mocked `status` read fails: the transport swallows it and stays
/// unknown (plan 322, D-32202).
bool _statusThrows = false;

/// The wrist's clock, moved by hand so a sync window's boundaries are asserted
/// exactly, never waited for (plan 322b: the shell cases hand this clock to
/// the engine, the paths and the window the spinner follows).
class _Clock {
  _Clock(this.now);

  DateTime now;

  DateTime call() => now;

  void advance(Duration delta) => now = now.add(delta);
}

DiagnosticsLog _log() => DiagnosticsLog(
  storage: InMemoryDiagnosticsStorage(),
  clock: () => DateTime.utc(2026, 11, 22, 9),
);

class _Harness {
  _Harness({this.log, this.clock})
    : store = InMemoryWatchSessionStore(),
      transport = WearWatchTransport(link: WatchLink(), diagnostics: log) {
    engine = WatchSessionEngine(
      store,
      onEmit: transport.send,
      clock: clock?.call,
    );
    paths = WatchSessionStartPaths(
      engine: engine,
      store: store,
      clock: clock?.call,
    );
    nutrition = WatchNutritionState(engine: engine, store: store);
    orchestrator = WatchSyncOrchestrator(
      transport: transport,
      paths: paths,
      engine: engine,
      nutrition: nutrition,
      progress: clock == null ? null : WatchSyncProgress(clock: clock!.call),
    );
  }

  final DiagnosticsLog? log;
  final _Clock? clock;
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
    diagnostics: log,
  );
}

Future<void> _open(WidgetTester tester, _Harness harness) async {
  await tester.pumpWidget(harness.app());
  for (var i = 0; i < 8; i++) {
    await tester.pump();
  }
}

/// Lets a scroll animation run out on the fake clock, never `pumpAndSettle`.
Future<void> _letScrollRest(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

/// The status line is the last item of the Start surface's scrolling list:
/// scroll until it is built and on screen.
Future<void> _revealLine(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -60));
    await _letScrollRest(tester);
    final status = find.byKey(WatchStartScreen.phoneStatusKey);
    if (status.evaluate().isNotEmpty) break;
  }
}

List<String> _reachability(DiagnosticsLog log) => [
  for (final event in log.events())
    if (event.kind == 'reachability') event.detail!,
];

/// One `routines_down` envelope, the shape
/// `test/wear_sync_progress_test.dart` carries (and
/// `test/wear_modality_start_screen_test.dart` before it).
Map<String, Object?> _routinesDown() => <String, Object?>{
  'protocolVersion': 1,
  'messageId': 'msg-routines-322b-p2',
  'type': 'routines_down',
  'origin': 'phone',
  'sentAt': '2026-01-05T09:00:00Z',
  'payload': <String, Object?>{
    'generatedAt': '2026-01-05T09:00:00Z',
    'routines': <Object?>[
      <String, Object?>{
        'routineId': 'routine-runners-322b-p2',
        'name': 'Runners',
        'updatedAt': '2026-01-05T09:00:00Z',
        'segments': <Object?>[
          <String, Object?>{
            'segmentId': 'seg-runners-322b-p2',
            'name': 'Main',
            'efforts': <Object?>[
              <String, Object?>{
                'effortId': 'eff-r-322b-p2',
                'exerciseId': 'ex-runner-322b-p2',
                'exerciseName': 'Runner',
                'effortKind': 'set',
                'capabilities': <String>['sets', 'reps', 'load'],
                'targets': <String, Object?>{'sets': 3, 'reps': 5},
              },
            ],
          },
        ],
      },
    ],
    'fallbackExercises': <Object?>[
      <String, Object?>{
        'exerciseId': 'ex-runner-322b-p2',
        'name': 'Runner',
        'capabilities': <String>['sets', 'reps', 'load'],
      },
    ],
  },
};

/// One `preferences_down` arrival: the shell reads only the reply type to
/// clear the no-answer line, and this harness hosts no preferences state, so
/// nothing validates the payload (plan 322b, S-32206).
Map<String, Object?> _preferencesDown() => <String, Object?>{
  'protocolVersion': 1,
  'messageId': 'msg-preferences-322b-p2',
  'type': 'preferences_down',
  'origin': 'phone',
  'sentAt': '2026-01-05T09:00:00Z',
  'payload': <String, Object?>{'units': <String, Object?>{}},
};

/// True when [target] is built and fully inside the test's window (the list
/// builds cached items too, so "found" does not mean "on screen").
bool _onScreen(WidgetTester tester, Finder target) {
  final hits = target.evaluate();
  if (hits.isEmpty) return false;
  final side = tester.view.physicalSize.height / tester.view.devicePixelRatio;
  final rect = tester.getRect(target);
  return rect.top >= 0 && rect.bottom <= side;
}

/// Scrolls [target] into the list's viewport and then fully on screen, down
/// first and back up, so a target above the current scroll reads again too.
Future<void> _reveal(WidgetTester tester, Finder target) async {
  for (var i = 0; i < 30 && !_onScreen(tester, target); i++) {
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -60));
    await _letScrollRest(tester);
  }
  for (var i = 0; i < 30 && !_onScreen(tester, target); i++) {
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 60));
    await _letScrollRest(tester);
  }
}

/// The Sync tap, with the button on screen first.
Future<void> _tapSync(WidgetTester tester) async {
  await _reveal(tester, find.text(WatchStartScreen.syncLabel));
  await tester.tap(find.text(WatchStartScreen.syncLabel));
  await tester.pump();
}

/// The launch catch-up's own sync window must not muddy a case: past the 20 s
/// cap the periodic tick ends itself on its next firing.
Future<void> _settleCatchUp(WidgetTester tester, _Clock clock) async {
  clock.advance(const Duration(seconds: 25));
  for (var i = 0; i < 3; i++) {
    await tester.pump(const Duration(milliseconds: 500));
  }
}

/// Opens the shell with the phone reachable, lets the launch catch-up's
/// window end, then drives a manual Sync to the no-answer state.
Future<void> _reachNoAnswer(
  WidgetTester tester,
  _Harness harness,
  _Clock clock,
) async {
  await _open(tester, harness);
  await _settleCatchUp(tester, clock);

  await _tapSync(tester);
  expect(
    find.byKey(WatchStartScreen.syncingKey),
    findsOneWidget,
    reason: 'the tap opened the window',
  );
  expect(
    find.text(WatchStartScreen.syncLabel),
    findsNothing,
    reason: 'the row takes the button’s place',
  );

  clock.advance(const Duration(seconds: 19));
  await tester.pump(const Duration(milliseconds: 500));
  expect(
    find.byKey(WatchStartScreen.syncingKey),
    findsOneWidget,
    reason: 'still under the cap',
  );
  expect(
    find.byKey(WatchStartScreen.phoneProblemKey),
    findsNothing,
    reason: 'no verdict before the window ends',
  );

  clock.advance(const Duration(seconds: 2));
  await tester.pump(const Duration(milliseconds: 500));
  expect(find.byKey(WatchStartScreen.syncingKey), findsNothing);
  await _reveal(tester, find.byKey(WatchStartScreen.phoneProblemKey));
  expect(find.text(WatchStartConnectionCopy.syncNoAnswerLabel), findsOneWidget);
}

void main() {
  setUp(() {
    _reachable = false;
    _statusThrows = false;
    _messenger.setMockMethodCallHandler(_methods, (call) async {
      if (_statusThrows) throw PlatformException(code: 'status_unavailable');
      return switch (call.method) {
        'status' => <String, Object?>{
          'supported': true,
          'paired': true,
          'appInstalled': true,
          'activated': true,
          'reachable': _reachable,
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

  testWidgets('S-32202 a cold start that has heard nothing says nothing', (
    tester,
  ) async {
    _statusThrows = true;
    final harness = _Harness();
    await _open(tester, harness);

    expect(find.byKey(WatchStartScreen.phoneStatusKey), findsNothing);
    expect(find.text(WatchStartConnectionCopy.connectedLabel), findsNothing);
    expect(find.text(WatchStartConnectionCopy.unreachableLabel), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('S-32202 the first answer shows its line', (tester) async {
    _reachable = true;
    final harness = _Harness();
    await _open(tester, harness);

    await _revealLine(tester);
    expect(find.byKey(WatchStartScreen.phoneStatusKey), findsOneWidget);
    expect(find.text(WatchStartConnectionCopy.connectedLabel), findsOneWidget);
    expect(find.text(WatchStartConnectionCopy.unreachableLabel), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('S-32202 a change redraws the idle Start screen, no ticker', (
    tester,
  ) async {
    _reachable = true;
    final harness = _Harness();
    await _open(tester, harness);
    await _revealLine(tester);
    expect(find.text(WatchStartConnectionCopy.connectedLabel), findsOneWidget);

    _reachable = false;
    await harness.transport.refreshReachability();
    await tester.pump();
    expect(
      find.text(WatchStartConnectionCopy.unreachableLabel),
      findsOneWidget,
    );
    expect(find.text(WatchStartConnectionCopy.connectedLabel), findsNothing);
    expect(
      tester.state<WearAppState>(find.byType(WearApp)).isTicking,
      isFalse,
      reason: 'an idle Start surface has no ticker (plan 281)',
    );

    _reachable = true;
    await harness.transport.refreshReachability();
    await tester.pump();
    expect(find.text(WatchStartConnectionCopy.connectedLabel), findsOneWidget);
    expect(find.text(WatchStartConnectionCopy.unreachableLabel), findsNothing);
    expect(tester.state<WearAppState>(find.byType(WearApp)).isTicking, isFalse);
  });

  testWidgets('S-32202 the reachability log line is still one per change', (
    tester,
  ) async {
    final log = _log();
    _reachable = true;
    final harness = _Harness(log: log);
    await _open(tester, harness);
    expect(_reachability(log), ['reachable'], reason: 'the boot answer');

    for (final target in const [false, false, true]) {
      _reachable = target;
      await harness.transport.refreshReachability();
      await tester.pump();
    }

    expect(_reachability(log), [
      'reachable',
      'unreachable',
      'reachable',
    ], reason: 'the repeat writes none');
  });

  group('S-32206 the shell follows the sync window (plan 322b)', () {
    testWidgets('S-32206 a Sync with no reply: spinner, then the no-answer '
        'line', (tester) async {
      _reachable = true;
      final clock = _Clock(DateTime.utc(2026, 9, 2, 9, 17, 33));
      final harness = _Harness(clock: clock);
      await _reachNoAnswer(tester, harness, clock);
    });

    testWidgets('S-32206 a reply ends the wait and no line is shown', (
      tester,
    ) async {
      _reachable = true;
      final clock = _Clock(DateTime.utc(2026, 9, 2, 9, 17, 33));
      final harness = _Harness(clock: clock);
      await _open(tester, harness);
      await _settleCatchUp(tester, clock);

      await _tapSync(tester);
      await harness.transport.deliver(_routinesDown());
      await tester.pump();

      clock.advance(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.byKey(WatchStartScreen.syncingKey),
        findsOneWidget,
        reason: 'still inside the quiet window',
      );

      clock.advance(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(WatchStartScreen.syncingKey), findsNothing);
      expect(find.byKey(WatchStartScreen.phoneProblemKey), findsNothing);
      expect(
        find.text(WatchStartConnectionCopy.syncNoAnswerLabel),
        findsNothing,
      );
    });

    testWidgets('S-32206 any reply clears the no-answer line', (tester) async {
      _reachable = true;
      final clock = _Clock(DateTime.utc(2026, 9, 2, 9, 17, 33));
      final harness = _Harness(clock: clock);
      await _reachNoAnswer(tester, harness, clock);

      await harness.transport.deliver(_preferencesDown());
      await tester.pump();
      expect(
        find.byKey(WatchStartScreen.phoneProblemKey),
        findsNothing,
        reason: 'an answer is an answer, whatever it carried',
      );
    });

    testWidgets('S-32206 a new Sync clears the line at once', (tester) async {
      _reachable = true;
      final clock = _Clock(DateTime.utc(2026, 9, 2, 9, 17, 33));
      final harness = _Harness(clock: clock);
      await _reachNoAnswer(tester, harness, clock);

      await _tapSync(tester);
      expect(find.byKey(WatchStartScreen.phoneProblemKey), findsNothing);
      expect(find.byKey(WatchStartScreen.syncingKey), findsOneWidget);

      // The new window is still open: end it the way the cap does, then let
      // the tree go so no timer is left pending.
      clock.advance(const Duration(seconds: 25));
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('S-32206 a launch catch-up never says no answer', (
      tester,
    ) async {
      _reachable = true;
      final clock = _Clock(DateTime.utc(2026, 9, 2, 9, 17, 33));
      final harness = _Harness(clock: clock);
      await _open(tester, harness);

      await _reveal(tester, find.byKey(WatchStartScreen.syncingKey));
      expect(find.byKey(WatchStartScreen.syncingKey), findsOneWidget);

      clock.advance(const Duration(seconds: 25));
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(find.byKey(WatchStartScreen.syncingKey), findsNothing);
      expect(find.byKey(WatchStartScreen.phoneProblemKey), findsNothing);
      expect(
        find.text(WatchStartConnectionCopy.syncNoAnswerLabel),
        findsNothing,
      );
    });

    testWidgets('S-32206 the idle surface runs no ticker once the window '
        'ends', (tester) async {
      _reachable = true;
      final clock = _Clock(DateTime.utc(2026, 9, 2, 9, 17, 33));
      final harness = _Harness(clock: clock);
      await _reachNoAnswer(tester, harness, clock);

      expect(
        tester.state<WearAppState>(find.byType(WearApp)).isTicking,
        isFalse,
        reason: 'an idle Start surface has no ticker (plan 281)',
      );
      expect(
        tester.state<WearAppState>(find.byType(WearApp)).isFollowingSync,
        isFalse,
        reason: 'the sync tick ends itself with the window',
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('S-32206 the sync tick runs only while a sync waits', (
      tester,
    ) async {
      _reachable = true;
      final clock = _Clock(DateTime.utc(2026, 9, 2, 9, 17, 33));
      final harness = _Harness(clock: clock);
      await _reachNoAnswer(tester, harness, clock);
      WearAppState shell() => tester.state<WearAppState>(find.byType(WearApp));
      expect(shell().isFollowingSync, isFalse);

      await tester.tap(find.text('Sync'));
      await tester.pump();
      expect(shell().isFollowingSync, isTrue, reason: 'a sync waits');

      clock.advance(const Duration(seconds: 21));
      await tester.pump(const Duration(milliseconds: 500));
      expect(shell().isFollowingSync, isFalse, reason: 'the window ended');
      await tester.pumpWidget(const SizedBox());
    });
  });
}
