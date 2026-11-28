// The Wear wrist stays connected like the Apple wrist (plan 335): a phone back
// in reach catches the wrist up by itself, the Sync button asks for everything,
// a dead phone link says so, and the Syncing row follows only a sync that asks
// for everything. Apple's twin is `ContentView.swift` 275-296 and 405-445.
//
// Plan: `docs/plans/2026-11-27-335-wear-connection-parity-plan/2026-11-27-335-wear-connection-parity-plan.md`.
//   S-33501 the phone becoming reachable catches the wrist up (a first sync
//           with no catalog opens the Syncing row, a later one does not)
//   S-33502 the Sync button asks for everything (no `since`)
//   S-33503 an automatic catch-up with a catalog held still asks for what changed
//   S-33504 a platform status with `supported: false` shows the link line
//   S-33505 the Syncing row follows only a sync that asks for everything
//   S-33506 source guards on the shell
//
// Mock-first, explicit pumps (the shell owns a 1 s timer while a sync window is
// open, so `pumpAndSettle` is never used).

import 'dart:io';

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
bool _supported = true;

/// The `sendMessage` frames the wrist sent, in order.
final List<Map<Object?, Object?>> _sent = [];

List<Map<Object?, Object?>> get _routineRequests => [
  for (final frame in _sent)
    if (frame['request'] == 'routines') frame,
];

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
    clock: clock?.call,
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

/// One `routines_down` envelope, the shape
/// `test/wear_sync_progress_test.dart` carries (and
/// `test/wear_modality_start_screen_test.dart` before it).
Map<String, Object?> _routinesDown() => <String, Object?>{
  'protocolVersion': 1,
  'messageId': 'msg-routines-335',
  'type': 'routines_down',
  'origin': 'phone',
  'sentAt': '2026-01-05T09:00:00Z',
  'payload': <String, Object?>{
    'generatedAt': '2026-01-05T09:00:00Z',
    'routines': <Object?>[
      <String, Object?>{
        'routineId': 'routine-runners-335',
        'name': 'Runners',
        'updatedAt': '2026-01-05T09:00:00Z',
        'segments': <Object?>[
          <String, Object?>{
            'segmentId': 'seg-runners-335',
            'name': 'Main',
            'efforts': <Object?>[
              <String, Object?>{
                'effortId': 'eff-r-335',
                'exerciseId': 'ex-runner-335',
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
        'exerciseId': 'ex-runner-335',
        'name': 'Runner',
        'capabilities': <String>['sets', 'reps', 'load'],
      },
    ],
  },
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


/// A transport that only counts what the orchestrator asks, for the unit arms.
class _FakeTransport implements WatchSyncTransport {
  final List<DateTime?> routineRequests = [];

  @override
  bool get isPhoneReachable => true;

  @override
  Future<void> requestRoutines({DateTime? since}) async =>
      routineRequests.add(since);

  @override
  Future<void> requestSnapshot() async {}

  @override
  Future<void> send(Map<String, Object?> envelope) async {}
}

Future<void> _flip(WidgetTester tester, _Harness harness, bool reachable) async {
  _reachable = reachable;
  await harness.transport.refreshReachability();
  for (var i = 0; i < 6; i++) {
    await tester.pump();
  }
}

void main() {
  setUp(() {
    _reachable = false;
    _supported = true;
    _sent.clear();
    _messenger.setMockMethodCallHandler(_methods, (call) async {
      if (call.method == 'sendMessage') {
        _sent.add((call.arguments as Map).cast<Object?, Object?>());
      }
      return switch (call.method) {
        'status' => <String, Object?>{
          'supported': _supported,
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

  group('S-33501 the phone back in reach catches the wrist up', () {
    testWidgets('S-33501 with no catalog: one request for everything and the '
        'Syncing row', (tester) async {
      final clock = _Clock(DateTime.utc(2026, 11, 28, 9));
      final harness = _Harness(clock: clock);
      await _open(tester, harness);
      expect(_routineRequests, isEmpty, reason: 'out of reach, nothing to ask');
      expect(find.byKey(WatchStartScreen.syncingKey), findsNothing);

      await _flip(tester, harness, true);

      expect(_routineRequests, hasLength(1));
      expect(_routineRequests.single.containsKey('since'), isFalse);
      await _reveal(tester, find.byKey(WatchStartScreen.syncingKey));
      expect(find.byKey(WatchStartScreen.syncingKey), findsOneWidget);
    });

    testWidgets('S-33501 with a catalog: one request for what changed, no '
        'Syncing row', (tester) async {
      final clock = _Clock(DateTime.utc(2026, 11, 28, 9));
      final harness = _Harness(clock: clock);
      await harness.orchestrator.receive(_routinesDown());
      expect(harness.paths.syncedAt, isNotNull);
      await _open(tester, harness);
      _sent.clear();

      await _flip(tester, harness, true);

      expect(_routineRequests, hasLength(1));
      expect(_routineRequests.single['since'], isA<String>());
      expect(find.byKey(WatchStartScreen.syncingKey), findsNothing);
    });

    testWidgets('S-33501 the phone going out of reach asks for nothing', (
      tester,
    ) async {
      _reachable = true;
      final clock = _Clock(DateTime.utc(2026, 11, 28, 9));
      final harness = _Harness(clock: clock);
      await harness.orchestrator.receive(_routinesDown());
      await _open(tester, harness);
      _sent.clear();

      await _flip(tester, harness, false);

      expect(_routineRequests, isEmpty);
    });
  });

  testWidgets('S-33501 a link-problem change alone, with the phone already in '
      'reach, asks for nothing', (tester) async {
    _reachable = true;
    final harness = _Harness(clock: _Clock(DateTime.utc(2026, 11, 28, 9)));
    await _open(tester, harness);
    _sent.clear();

    _supported = false;
    await harness.transport.refreshReachability();
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }

    expect(harness.transport.isLinkUnavailable, isTrue);
    expect(_routineRequests, isEmpty);
  });

  group('S-33502 the Sync button asks for everything', () {
    testWidgets('S-33502 a held catalog, the tap carries no since', (
      tester,
    ) async {
      _reachable = true;
      final clock = _Clock(DateTime.utc(2026, 11, 28, 9));
      final harness = _Harness(clock: clock);
      await harness.orchestrator.receive(_routinesDown());
      await _open(tester, harness);
      await _settleCatchUp(tester, clock);
      _sent.clear();

      await _tapSync(tester);

      expect(_routineRequests, hasLength(1));
      expect(
        _routineRequests.single.containsKey('since'),
        isFalse,
        reason: 'the way out when the phone says nothing changed wrongly',
      );
      expect(find.byKey(WatchStartScreen.syncingKey), findsOneWidget);
    });
  });

  group('S-33503 the automatic catch-up asks for what changed', () {
    testWidgets('S-33503 the launch catch-up with a catalog carries since', (
      tester,
    ) async {
      _reachable = true;
      final clock = _Clock(DateTime.utc(2026, 11, 28, 9));
      final harness = _Harness(clock: clock);
      await harness.orchestrator.receive(_routinesDown());

      await _open(tester, harness);

      expect(_routineRequests, isNotEmpty);
      expect(_routineRequests.first['since'], isA<String>());
    });
  });

  group('S-33504 a dead phone link says so', () {
    testWidgets('S-33504 supported false shows the Apple sentence', (
      tester,
    ) async {
      _supported = false;
      final log = _log();
      final harness = _Harness(
        clock: _Clock(DateTime.utc(2026, 11, 28, 9)),
        log: log,
      );
      await _open(tester, harness);

      await _reveal(tester, find.byKey(WatchStartScreen.phoneProblemKey));
      expect(
        find.text(WatchStartConnectionCopy.linkUnavailableLabel),
        findsOneWidget,
      );
      expect(
        WatchStartConnectionCopy.linkUnavailableLabel,
        'Phone link unavailable. Restart the watch app.',
      );
      expect([
        for (final event in log.events())
          if (event.kind == 'link_problem') event.detail,
      ], ['true']);
    });

    testWidgets('S-33504 supported true shows no line', (tester) async {
      _reachable = true;
      final harness = _Harness(clock: _Clock(DateTime.utc(2026, 11, 28, 9)));
      await _open(tester, harness);

      expect(find.byKey(WatchStartScreen.phoneProblemKey), findsNothing);
      expect(
        find.text(WatchStartConnectionCopy.linkUnavailableLabel),
        findsNothing,
      );
    });

    testWidgets('S-33504 the link line outranks a Sync that got no answer', (
      tester,
    ) async {
      _supported = false;
      _reachable = true;
      final clock = _Clock(DateTime.utc(2026, 11, 28, 9));
      final harness = _Harness(clock: clock);
      await _open(tester, harness);
      await _settleCatchUp(tester, clock);
      await _tapSync(tester);
      clock.advance(const Duration(seconds: 25));
      await tester.pump(const Duration(milliseconds: 500));

      await _reveal(tester, find.byKey(WatchStartScreen.phoneProblemKey));
      expect(
        find.text(WatchStartConnectionCopy.linkUnavailableLabel),
        findsOneWidget,
      );
      expect(
        find.text(WatchStartConnectionCopy.syncNoAnswerLabel),
        findsNothing,
      );
    });
  });

  group('S-33505 the Syncing row follows only a sync that asks for everything',
      () {
    test('S-33505 reconnect true opens no window, the default does', () async {
      final transport = _FakeTransport();
      final store = InMemoryWatchSessionStore();
      final engine = WatchSessionEngine(store);
      final paths = WatchSessionStartPaths(engine: engine, store: store);
      final orchestrator = WatchSyncOrchestrator(
        transport: transport,
        paths: paths,
        engine: engine,
      );

      await orchestrator.sync(reconnect: true);
      expect(orchestrator.progress.isActive(), isFalse);

      await orchestrator.sync();
      expect(orchestrator.progress.isActive(), isTrue);
    });

    testWidgets('S-33505 a launch with a catalog held shows no Syncing row', (
      tester,
    ) async {
      _reachable = true;
      final harness = _Harness(clock: _Clock(DateTime.utc(2026, 11, 28, 9)));
      await harness.orchestrator.receive(_routinesDown());

      await _open(tester, harness);

      expect(find.byKey(WatchStartScreen.syncingKey), findsNothing);
    });

    testWidgets('S-33505 a first launch with none shows it', (tester) async {
      _reachable = true;
      final harness = _Harness(clock: _Clock(DateTime.utc(2026, 11, 28, 9)));

      await _open(tester, harness);

      await _reveal(tester, find.byKey(WatchStartScreen.syncingKey));
      expect(find.byKey(WatchStartScreen.syncingKey), findsOneWidget);
    });
  });

  test('S-33506 the shell source carries the statements', () {
    final source = File(
      'lib/watch/app/wear_app.dart',
    ).readAsStringSync().replaceAll('\r\n', '\n');

    expect(
      source,
      contains('if (widget.transport.isPhoneReachable && !wasReachable) {'),
    );
    expect(
      source,
      contains('final syncing = widget.orchestrator.sync(reconnect: false);'),
    );
    expect(source, isNot(contains('sync(reconnect: true)')));
    expect(
      source,
      contains('widget.transport.isLinkUnavailable'),
      reason: 'the Start screen reads the link problem from the transport',
    );
  });
}
