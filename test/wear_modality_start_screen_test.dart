// The Start screen's modality grid, its start mode and the cancel rule
// (plan 314, S-31410..S-31417).
//
// Mock-first: an in-memory store, no real `Future.delayed`, and the state
// (`routines_down` / `planned_down` envelopes) applied before the first
// `pumpWidget`. The helpers are the ones `wear_planned_start_screen_test.dart`
// carries, adapted for this file's scenarios only.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omnitrain/core/sync_protocol/message_validator.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/session/watch_records.dart';
import 'package:omnitrain/watch/start/watch_exercise_picker.dart';
import 'package:omnitrain/watch/start/watch_routine_catalog.dart';
import 'package:omnitrain/watch/start/watch_session_start_paths.dart';
import 'package:omnitrain/watch/start/watch_start_screen.dart';

/// The wrist's clock: a LOCAL 10:00 converted, so `toLocal()` lands on local
/// 10:00 of 2026-11-23 on every machine (the plans below are built from LOCAL
/// `DateTime`s, and the day filter reads the wrist's own local calendar).
final DateTime _now = DateTime(2026, 11, 23, 10, 0).toUtc();

final DateTime _today = DateTime(2026, 11, 23);

/// The shared schemas, keyed the way `$ref` addresses them.
SyncProtocolValidator _validator() {
  final root = Directory(
    '${Directory.current.path}/watch/sync_protocol/schemas',
  );
  return SyncProtocolValidator({
    for (final file in root.listSync(recursive: true).whereType<File>())
      if (file.path.endsWith('.json'))
        file.path.substring(root.path.length + 1).replaceAll(r'\', '/'): jsonDecode(
          file.readAsStringSync(),
        ),
  });
}

Map<String, Object?> _exercise(String exerciseId, String name) =>
    <String, Object?>{
      'exerciseId': exerciseId,
      'name': name,
      'capabilities': <String>['sets', 'reps', 'load'],
    };

Map<String, Object?> _effort(String effortId) => <String, Object?>{
  'effortId': effortId,
  'exerciseId': 'r2',
  'exerciseName': 'Runner Two',
  'effortKind': 'set',
  'capabilities': <String>['sets', 'reps', 'load'],
  'targets': <String, Object?>{'sets': 3, 'reps': 5},
};

/// The routines catalog of the wiring test: one routine whose single effort is
/// on `r2`, and a fallback list that names `r1` and `r2`. [count] routines
/// carry the same single effort, so the fallback list covers them all.
Map<String, Object?> _routinesDown({int count = 1}) => <String, Object?>{
  'protocolVersion': 1,
  'messageId': 'msg-routines-p2b2',
  'type': 'routines_down',
  'origin': 'phone',
  'sentAt': '2026-01-05T09:00:00Z',
  'payload': <String, Object?>{
    'generatedAt': '2026-01-05T09:00:00Z',
    'routines': <Object?>[
      for (var i = 1; i <= count; i++)
        <String, Object?>{
          'routineId': i == 1 ? 'routine-runners' : 'routine-runners-$i',
          'name': i == 1 ? 'Runners' : 'Runners $i',
          'updatedAt': '2026-01-05T09:00:00Z',
          'segments': <Object?>[
            <String, Object?>{
              'segmentId': 'seg-runners-$i',
              'name': 'Main',
              'efforts': <Object?>[_effort('eff-r2-$i')],
            },
          ],
        },
    ],
    'fallbackExercises': <Object?>[
      _exercise('r1', 'Runner One'),
      _exercise('r2', 'Runner Two'),
    ],
  },
};

/// One `planned_down` envelope: one frame, never batched.
Map<String, Object?> _plannedEnvelope({
  required String generatedAt,
  required List<Map<String, Object?>> plans,
}) => <String, Object?>{
  'protocolVersion': 1,
  'messageId': 'msg-planned-$generatedAt',
  'type': 'planned_down',
  'origin': 'phone',
  'sentAt': generatedAt,
  'payload': <String, Object?>{'generatedAt': generatedAt, 'plans': plans},
};

/// One plan of the payload: the five required keys, and the optionals only
/// when given (a free plan carries no `routineTemplateId` key at all).
Map<String, Object?> _plan(
  String id,
  String name,
  DateTime scheduledLocal, {
  String? routineTemplateId,
  String? modality,
}) => <String, Object?>{
  'plannedSessionId': id,
  'name': name,
  // LOCAL milliseconds: the wrist compares them against its own local day.
  'scheduledDateMs': scheduledLocal.millisecondsSinceEpoch,
  'createdAtMs': 1,
  'updatedAtMs': 1,
  'routineTemplateId': ?routineTemplateId,
  'modality': ?modality,
};

List<Map<String, Object?>> _startedFrames(List<Map<String, Object?>> frames) =>
    [
      for (final frame in frames)
        if (frame['type'] == 'session_started') frame,
    ];

/// The frames that end a session as given up (the engine's own lifecycle).
List<Map<String, Object?>> _abandonedFrames(
  List<Map<String, Object?>> frames,
) => [
  for (final frame in frames)
    if (frame['type'] == 'session_lifecycle' &&
        (frame['payload']! as Map)['state'] == 'abandoned')
      frame,
];

/// Paths whose two ways of storing a pick wait on a gate the test holds, so a
/// pick can be kept in flight while the test presses back (S-31417).
class _GatedPaths extends WatchSessionStartPaths {
  _GatedPaths(
    this.gate, {
    required super.engine,
    required super.store,
    required super.validator,
    required super.clock,
  });

  final Completer<void> gate;

  @override
  Future<WatchSessionRecord> startModalityWorkout(
    String modality,
    WatchCatalogExercise exercise,
  ) async {
    await gate.future;
    return super.startModalityWorkout(modality, exercise);
  }

  @override
  Future<WatchSessionRecord> addExerciseToSession(
    WatchCatalogExercise exercise, {
    int? atIndex,
    String? effortKind,
  }) async {
    await gate.future;
    return super.addExerciseToSession(
      exercise,
      atIndex: atIndex,
      effortKind: effortKind,
    );
  }
}

/// One harness: the store, the engine, the paths over them, and everything
/// each has reported. The envelopes are applied to the paths BEFORE the first
/// `pumpWidget`, so the screen draws the state the scenario names.
class _Harness {
  final InMemoryWatchSessionStore store = InMemoryWatchSessionStore();
  final List<Map<String, Object?>> frames = <Map<String, Object?>>[];
  final List<WatchSessionRecord> started = <WatchSessionRecord>[];
  late final WatchSessionEngine engine;
  late final WatchSessionStartPaths paths;

  _Harness({Completer<void>? gate}) {
    DateTime clock() => _now;
    engine = WatchSessionEngine(
      store,
      validator: _validator(),
      clock: clock,
      onEmit: frames.add,
    );
    paths = gate == null
        ? WatchSessionStartPaths(
            engine: engine,
            store: store,
            validator: _validator(),
            clock: clock,
          )
        : _GatedPaths(
            gate,
            engine: engine,
            store: store,
            validator: _validator(),
            clock: clock,
          );
  }

  Future<void> applyRoutines([Map<String, Object?>? envelope]) async {
    final result = await paths.applyRoutinesDown(envelope ?? _routinesDown());
    expect(result.decision.accepted, isTrue, reason: 'fixture routines hold');
  }

  Future<void> applyPlans(List<Map<String, Object?>> plans) async {
    final result = await paths.applyPlannedDown(
      _plannedEnvelope(generatedAt: '2026-11-23T09:00:00Z', plans: plans),
    );
    expect(result.decision.accepted, isTrue, reason: 'fixture plans conform');
  }
}

Future<void> _open(
  WidgetTester tester, {
  required _Harness h,
  double width = 800,
  double height = 600,
  void Function()? onSessionCancelled,
  bool everyButton = false,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(useMaterial3: true, brightness: Brightness.dark),
      home: WatchStartScreen(
        paths: h.paths,
        onSessionStarted: h.started.add,
        onSessionCancelled: onSessionCancelled,
        onRequestSync: everyButton ? () {} : null,
        onOpenNutrition: everyButton ? () {} : null,
        onOpenDiagnostics: everyButton ? () {} : null,
      ),
    ),
  );
  await tester.pump();
}

Finder _button(String label) => find.ancestor(
  of: find.text(label),
  matching: find.byWidgetPredicate(
    (widget) => widget is FilledButton || widget is OutlinedButton,
  ),
);

/// The cell of a label: its own `Material`, nearest ancestor first. The tests
/// that measure it also assert its colour, so a wrong pick fails loudly.
Finder _cell(String label) =>
    find.ancestor(of: find.text(label), matching: find.byType(Material)).first;

/// Taps and then lets the FakeAsync clock flush the awaits the tap started
/// (a store append, a route push or pop).
Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  for (final (double width, double height) in const [
    (800.0, 600.0),
    (192.0, 192.0),
    (227.0, 227.0),
  ]) {
    testWidgets(
      'S-31410 ${width.round()}x${height.round()} the four cells, their '
      'colours and their semantics',
      (tester) async {
        final handle = tester.ensureSemantics();
        final h = _Harness();
        await h.applyRoutines();
        await _open(tester, h: h, width: width, height: height);

        expect(find.text('Cardio'), findsOneWidget);
        expect(find.text('Resistance'), findsOneWidget);
        expect(find.text('Sports'), findsOneWidget);
        expect(find.text('Isometric'), findsOneWidget);

        final cardio = tester.getRect(_cell('Cardio'));
        final resistance = tester.getRect(_cell('Resistance'));
        final sports = tester.getRect(_cell('Sports'));
        final isometric = tester.getRect(_cell('Isometric'));

        // Row one: Cardio, Resistance to its right, the same top.
        expect(cardio.top, resistance.top);
        expect(cardio.left, lessThan(resistance.left));
        // Row two: Sports under Cardio, the same left; Isometric to its
        // right, the same top.
        expect(sports.top, greaterThan(cardio.top));
        expect(sports.left, cardio.left);
        expect(isometric.top, sports.top);
        expect(isometric.left, greaterThan(sports.left));

        expect(
          tester.widget<Material>(_cell('Cardio')).color,
          const Color(0xFF43A047),
        );
        expect(
          tester.widget<Material>(_cell('Resistance')).color,
          const Color(0xFF5B9BD5),
        );
        expect(
          tester.widget<Material>(_cell('Sports')).color,
          const Color(0xFFE63946),
        );
        expect(
          tester.widget<Material>(_cell('Isometric')).color,
          const Color(0xFFFFA726),
        );

        expect(find.bySemanticsLabel('Start Cardio workout'), findsOneWidget);
        expect(
          find.bySemanticsLabel('Start Resistance workout'),
          findsOneWidget,
        );
        expect(find.bySemanticsLabel('Start Sports workout'), findsOneWidget);
        expect(
          find.bySemanticsLabel('Start Isometric workout'),
          findsOneWidget,
        );

        handle.dispose();
      },
    );
  }

  testWidgets('S-31411 192x192 the cell size, the gaps and the inset', (
    tester,
  ) async {
    final h = _Harness();
    await h.applyRoutines(_routinesDown(count: 12));
    await h.applyPlans([
      _plan(
        'plan-push',
        'Push today',
        _today,
        routineTemplateId: 'routine-runners',
      ),
    ]);
    await _open(tester, h: h, width: 192, height: 192);

    expect(tester.takeException(), isNull);
    final cardio = tester.getRect(_cell('Cardio'));
    final resistance = tester.getRect(_cell('Resistance'));
    final sports = tester.getRect(_cell('Sports'));
    final isometric = tester.getRect(_cell('Isometric'));
    for (final rect in [cardio, resistance, sports, isometric]) {
      expect(rect.width, 86.0);
      // (192 - 16 - 4) / 2 = 86 wide; 86 / 1.4 tall, under the 72 cap.
      expect(rect.height, closeTo(61.4286, 0.01));
    }
    expect(resistance.left - cardio.right, 4);
    expect(sports.top - cardio.bottom, 4);
    expect(cardio.top, greaterThanOrEqualTo(16));
    final planned = tester.getRect(_button('Push today'));
    expect(planned.top - sports.bottom, 4);
  });

  testWidgets('S-31411 227x227 the cell height is capped at 72', (
    tester,
  ) async {
    final h = _Harness();
    await h.applyRoutines(_routinesDown(count: 12));
    await h.applyPlans([
      _plan(
        'plan-push',
        'Push today',
        _today,
        routineTemplateId: 'routine-runners',
      ),
    ]);
    await _open(tester, h: h, width: 227, height: 227);

    expect(tester.takeException(), isNull);
    for (final label in ['Cardio', 'Resistance', 'Sports', 'Isometric']) {
      final rect = tester.getRect(_cell(label));
      expect(rect.width, 103.5);
      expect(rect.height, 72);
    }
  });

  testWidgets('S-31411 800x600 the roomy cell and the list order', (
    tester,
  ) async {
    final h = _Harness();
    await h.applyRoutines(_routinesDown(count: 12));
    await h.applyPlans([
      _plan(
        'plan-push',
        'Push today',
        _today,
        routineTemplateId: 'routine-runners',
      ),
    ]);
    await _open(tester, h: h);

    expect(tester.takeException(), isNull);
    for (final label in ['Cardio', 'Resistance', 'Sports', 'Isometric']) {
      final rect = tester.getRect(_cell(label));
      expect(rect.width, 390);
      expect(rect.height, 72);
    }
    final cardio = tester.getRect(_cell('Cardio'));
    final planned = tester.getRect(_button('Push today'));
    final firstRoutine = tester.getRect(_button('Runners'));
    expect(cardio.top, lessThan(planned.top));
    expect(planned.top, lessThan(firstRoutine.top));
  });

  testWidgets('S-31411 300x300 the roomy layout with every button holds', (
    tester,
  ) async {
    final h = _Harness();
    await h.applyRoutines(_routinesDown(count: 3));
    h.paths.phoneReachable = true;
    await _open(tester, h: h, width: 300, height: 300, everyButton: true);

    expect(tester.takeException(), isNull);
    expect(find.text('Cardio'), findsOneWidget);
    expect(find.text('Resistance'), findsOneWidget);
    expect(find.text('Sports'), findsOneWidget);
    expect(find.text('Isometric'), findsOneWidget);
  });

  testWidgets('S-31412 tapping Sports starts nothing until a pick', (
    tester,
  ) async {
    final h = _Harness();
    await h.applyRoutines();
    await _open(tester, h: h);

    await _tap(tester, find.text('Sports'));

    expect(h.started, isEmpty);
    expect(h.engine.session, isNull);
    expect(h.frames, isEmpty);
    expect(find.byType(WatchExercisePickerScreen), findsOneWidget);
    expect(h.paths.pendingModalityStart, 'sports');

    await _tap(tester, find.text('Runner One'));

    expect(h.started, hasLength(1));
    final session = h.started.single;
    expect(session.modality, 'sports');
    expect(session.exercises, hasLength(1));
    expect(session.exercises.single['exerciseId'], 'r1');
    expect(session.exercises.single['effortKind'], 'round');
    expect(_startedFrames(h.frames), isEmpty);
    expect(find.byType(WatchExercisePickerScreen), findsNothing);
  });

  testWidgets('S-31413 tapping Cardio and backing out leaves nothing behind', (
    tester,
  ) async {
    var cancelled = 0;
    final h = _Harness();
    await h.applyRoutines();
    await _open(tester, h: h, onSessionCancelled: () => cancelled++);

    await _tap(tester, find.text('Cardio'));
    expect(find.byType(WatchExercisePickerScreen), findsOneWidget);

    Navigator.of(tester.element(find.byType(WatchExercisePickerScreen))).pop();
    await tester.pumpAndSettle();

    expect(h.engine.session, isNull);
    expect(h.paths.pendingModalityStart, isNull);
    expect(h.frames, isEmpty);
    expect(cancelled, 0);
    expect(h.started, isEmpty);
  });

  testWidgets(
    'S-31414a backing out of a free plan abandons the empty session',
    (tester) async {
      var cancelled = 0;
      final h = _Harness();
      await h.applyRoutines();
      await h.applyPlans([_plan('plan-hill', 'Hill sprints', _today)]);
      await _open(tester, h: h, onSessionCancelled: () => cancelled++);

      await _tap(tester, _button('Hill sprints'));
      expect(find.byType(WatchExercisePickerScreen), findsOneWidget);
      expect(h.engine.session!.status, WatchSessionStatus.active);
      expect(h.engine.session!.exercises, isEmpty);

      Navigator.of(
        tester.element(find.byType(WatchExercisePickerScreen)),
      ).pop();
      await tester.pumpAndSettle();

      expect(h.engine.session!.status, WatchSessionStatus.abandoned);
      expect(_abandonedFrames(h.frames), hasLength(1));
      expect(cancelled, 1);
    },
  );

  testWidgets('S-31414b a pick keeps the free session alive', (tester) async {
    var cancelled = 0;
    final h = _Harness();
    await h.applyRoutines();
    await h.applyPlans([_plan('plan-hill', 'Hill sprints', _today)]);
    await _open(tester, h: h, onSessionCancelled: () => cancelled++);

    await _tap(tester, _button('Hill sprints'));
    expect(find.byType(WatchExercisePickerScreen), findsOneWidget);

    await _tap(tester, find.text('Runner One'));

    expect(h.started, hasLength(1));
    final session = h.started.single;
    expect(session.exercises, hasLength(1));
    expect(session.exercises.single['exerciseId'], 'r1');
    expect(session.exercises.single['name'], 'Runner One');
    expect(cancelled, 0);
    expect(h.engine.session!.status, WatchSessionStatus.active);
  });

  testWidgets(
    'S-31414c a session that grew while the picker was open is kept',
    (tester) async {
      var cancelled = 0;
      final h = _Harness();
      await h.applyRoutines();
      await h.applyPlans([_plan('plan-hill', 'Hill sprints', _today)]);
      await _open(tester, h: h, onSessionCancelled: () => cancelled++);

      await _tap(tester, _button('Hill sprints'));
      expect(find.byType(WatchExercisePickerScreen), findsOneWidget);

      await tester.runAsync(() async {
        await h.engine.insertExercise(
          const WatchCatalogExercise(
            exerciseId: 'p1',
            name: 'Pushed',
            capabilities: ['sets', 'reps', 'load'],
          ).toSlot(),
          moveTo: false,
        );
      });

      Navigator.of(
        tester.element(find.byType(WatchExercisePickerScreen)),
      ).pop();
      await tester.pumpAndSettle();

      expect(h.engine.session!.status, WatchSessionStatus.active);
      expect(h.engine.session!.exercises, hasLength(1));
      expect(h.engine.session!.exercises.single['name'], 'Pushed');
      expect(cancelled, 0);
      expect(_abandonedFrames(h.frames), isEmpty);
    },
  );

  testWidgets('S-31415 800x600 no Free workout button', (tester) async {
    final h = _Harness();
    await h.applyRoutines();
    await _open(tester, h: h);

    expect(find.text('Free workout'), findsNothing);
    expect(find.textContaining('Free workout'), findsNothing);
  });

  testWidgets(
    'S-31417a backing out while a modality pick is stored keeps the list '
    'until the pick lands',
    (tester) async {
      final gate = Completer<void>();
      final h = _Harness(gate: gate);
      await h.applyRoutines();
      await _open(tester, h: h);
      await _tap(tester, find.text('Sports'));

      await tester.tap(find.text('Runner One'));
      await tester.pump();
      expect(await tester.binding.handlePopRoute(), isTrue);
      // Settle: a route that was popped would be gone, not mid-transition.
      await tester.pumpAndSettle();

      expect(
        find.byType(WatchExercisePickerScreen),
        findsOneWidget,
        reason: 'back is refused while the pick is in flight',
      );

      gate.complete();
      await tester.pumpAndSettle();

      expect(h.started, hasLength(1));
      expect(h.started.single.modality, 'sports');
      expect(h.started.single.exercises.single['exerciseId'], 'r1');
      expect(find.byType(WatchExercisePickerScreen), findsNothing);
    },
  );

  testWidgets(
    'S-31417b backing out while a free plan pick is stored does not abandon '
    'the session',
    (tester) async {
      var cancelled = 0;
      final gate = Completer<void>();
      final h = _Harness(gate: gate);
      await h.applyRoutines();
      await h.applyPlans([_plan('plan-hill', 'Hill sprints', _today)]);
      await _open(tester, h: h, onSessionCancelled: () => cancelled++);
      await _tap(tester, _button('Hill sprints'));

      await tester.tap(find.text('Runner One'));
      await tester.pump();
      expect(await tester.binding.handlePopRoute(), isTrue);
      // Settle: a route that was popped would be gone, not mid-transition.
      await tester.pumpAndSettle();

      expect(find.byType(WatchExercisePickerScreen), findsOneWidget);
      expect(h.engine.session!.status, WatchSessionStatus.active);
      expect(_abandonedFrames(h.frames), isEmpty);

      gate.complete();
      await tester.pumpAndSettle();

      expect(h.started, hasLength(1));
      expect(h.started.single.exercises.single['exerciseId'], 'r1');
      expect(h.engine.session!.status, WatchSessionStatus.active);
      expect(_abandonedFrames(h.frames), isEmpty);
      expect(cancelled, 0);
    },
  );

  for (final side in const [192.0, 227.0]) {
    testWidgets('S-31415 ${side.round()}x${side.round()} no Free workout after '
        'scrolling to the end', (tester) async {
      final h = _Harness();
      await h.applyRoutines();
      await _open(tester, h: h, width: side, height: side);

      expect(find.text('Free workout'), findsNothing);
      expect(find.textContaining('Free workout'), findsNothing);

      for (var i = 0; i < 30; i++) {
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -60));
        await tester.pump();
        expect(find.text('Free workout'), findsNothing);
      }
      await tester.pumpAndSettle();

      expect(find.text('Free workout'), findsNothing);
      expect(find.textContaining('Free workout'), findsNothing);
    });
  }
}
