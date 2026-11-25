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

const MethodChannel _methods = MethodChannel('omnitrain/watch_link/methods');
const EventChannel _events = EventChannel('omnitrain/watch_link/events');

TestDefaultBinaryMessenger get _messenger =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

bool _reachable = false;

/// The mocked `status` read fails: the transport swallows it and stays
/// unknown (plan 322, D-32202).
bool _statusThrows = false;

DiagnosticsLog _log() => DiagnosticsLog(
  storage: InMemoryDiagnosticsStorage(),
  clock: () => DateTime.utc(2026, 11, 22, 9),
);

class _Harness {
  _Harness({this.log})
    : store = InMemoryWatchSessionStore(),
      transport = WearWatchTransport(link: WatchLink(), diagnostics: log) {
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

  final DiagnosticsLog? log;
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
}
