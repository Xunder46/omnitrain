// The Wear shell paints the Start screen before the restore ends, and ignores
// taps until it does (plan 340, D-34006).
//
// Scenario mapping:
//   S-34013 the shell bumps the Start screen's revision on every arrival: a
//           frame from the phone clears the missing-routine sentence
//   S-34014 a held restore: the Start screen paints at once with no spinner,
//           a tap misses, and the same tap opens the picker once restore ends
//
// Mock-first: an in-memory store, mock channels and never a real
// `Future.delayed` inside `testWidgets` (FakeAsync would hang on it). The
// store's `readAll` — the first read the launch's restore waits on — is held
// behind a `Completer` the test completes. Explicit pumps only, never
// `pumpAndSettle`: a timer of the launch's catch-up may still be alive.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain_watch_link/omnitrain_watch_link.dart';

import 'package:omnitrain/core/services/diagnostics_log.dart';
import 'package:omnitrain/core/sync_protocol/message_validator.dart';
import 'package:omnitrain/watch/app/wear_app.dart';
import 'package:omnitrain/watch/app/wear_watch_transport.dart';
import 'package:omnitrain/watch/nutrition/watch_nutrition_state.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/session/watch_records.dart';
import 'package:omnitrain/watch/session/watch_session_store.dart';
import 'package:omnitrain/watch/start/watch_routine_catalog.dart';
import 'package:omnitrain/watch/start/watch_exercise_picker.dart';
import 'package:omnitrain/watch/start/watch_session_start_paths.dart';
import 'package:omnitrain/watch/start/watch_start_screen.dart';
import 'package:omnitrain/watch/start/watch_sync_orchestrator.dart';

const MethodChannel _methods = MethodChannel('omnitrain/watch_link/methods');
const EventChannel _events = EventChannel('omnitrain/watch_link/events');

TestDefaultBinaryMessenger get _messenger =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

/// The store whose `readAll` — the read the launch's restore (`restore`, and
/// before it `peekStoredSession`) waits on first — is held behind a gate the
/// test completes.
class _SlowStore extends InMemoryWatchSessionStore {
  final Completer<void> gate = Completer<void>();

  @override
  Future<WatchStoreContents> readAll() async {
    await gate.future;
    return super.readAll();
  }
}

/// A paths object whose one routine is gone by the time it is tapped: the
/// start throws the `StateError` the Start screen turns into its sentence.
class _MissingRoutinePaths extends WatchSessionStartPaths {
  _MissingRoutinePaths({required super.engine, required super.store});

  @override
  List<WatchRoutine> get routines => <WatchRoutine>[
    WatchRoutine(
      routineId: 'gone',
      name: 'Gone Routine',
      updatedAt: DateTime.utc(2026),
      segments: const [],
    ),
  ];

  @override
  Future<WatchSessionRecord> startFromRoutine(String routineId) async =>
      throw StateError('gone');
}

/// One `receipt` frame, the shape the phone's own bridge writes.
Map<String, Object?> _receipt() => <String, Object?>{
  'protocolVersion': SyncProtocolValidator.protocolVersion,
  'messageId': 'msg-receipt-34013',
  'type': 'receipt',
  'origin': 'phone',
  'sentAt': '2026-11-29T09:00:00Z',
  'payload': <String, Object?>{'entryIds': <String>[]},
};

class _Harness {
  _Harness({
    this.log,
    InMemoryWatchSessionStore? injected,
    bool missingRoutine = false,
  }) : store = injected ?? InMemoryWatchSessionStore(),
      transport = WearWatchTransport(link: WatchLink(), diagnostics: log) {
    engine = WatchSessionEngine(store, onEmit: transport.send);
    paths = missingRoutine
        ? _MissingRoutinePaths(engine: engine, store: store)
        : WatchSessionStartPaths(engine: engine, store: store);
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

void main() {
  setUp(() {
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
  });

  tearDown(() {
    _messenger.setMockMethodCallHandler(_methods, null);
    _messenger.setMockStreamHandler(_events, null);
  });

  testWidgets('S-34013 a frame from the phone clears the missing-routine '
      'sentence, through the shell', (tester) async {
    final harness = _Harness(missingRoutine: true);
    await tester.pumpWidget(harness.app());
    for (var i = 0; i < 8; i++) {
      await tester.pump();
    }

    await tester.tap(find.text('Gone Routine'));
    await tester.pump();
    await tester.pump();
    expect(find.text(WatchStartScreen.routineMissingLabel), findsOneWidget);

    await harness.transport.deliver(_receipt());
    await tester.pump();
    await tester.pump();
    expect(find.text(WatchStartScreen.routineMissingLabel), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('S-34014 a held restore paints the Start screen, ignores a tap, '
      'then the same tap opens the picker', (tester) async {
    final slow = _SlowStore();
    final harness = _Harness(injected: slow);
    await tester.pumpWidget(harness.app());
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }

    // (a) Painted while the restore still waits, no spinner anywhere.
    expect(find.byType(WatchStartScreen), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Cardio'), findsOneWidget);

    // (b) The tap misses: the shell paints the Start screen behind an
    // `IgnorePointer` until the restore ends. The same tap after the gate
    // must hit, so the miss is the pointer guard's doing.
    await tester.tap(find.text('Cardio'), warnIfMissed: false);
    await tester.pump();
    await tester.pump();
    expect(find.byType(WatchExercisePickerScreen), findsNothing);

    // (c) The restore ends; the same tap now opens the exercise picker.
    slow.gate.complete();
    for (var i = 0; i < 8; i++) {
      await tester.pump();
    }
    await tester.tap(find.text('Cardio'), warnIfMissed: false);
    await tester.pump();
    await tester.pump();
    expect(find.byType(WatchExercisePickerScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
