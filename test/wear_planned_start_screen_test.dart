// The Start screen's planned button, the picker and the missing-routine
// notice (plan 313, S-31310..S-31316).
//
// Mock-first: an in-memory store, no real `Future.delayed`, and the state
// (`routines_down` / `planned_down` envelopes) applied before the first
// `pumpWidget`. The Hive side of the plans is covered by
// `wear_planned_down_test.dart`; this file reads the screen's behaviour.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omnitrain/core/constants/omni_theme.dart';
import 'package:omnitrain/core/sync_protocol/message_validator.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/session/watch_records.dart';
import 'package:omnitrain/watch/start/watch_exercise_picker.dart';
import 'package:omnitrain/watch/start/watch_planned_picker.dart';
import 'package:omnitrain/watch/start/watch_session_start_paths.dart';
import 'package:omnitrain/watch/start/watch_start_screen.dart';

/// The wrist's clock: a LOCAL 10:00 converted, so `toLocal()` lands on local
/// 10:00 of 2026-11-23 on every machine (the plans below are built from LOCAL
/// `DateTime`s, and the day filter reads the wrist's own local calendar).
final DateTime _now = DateTime(2026, 11, 23, 10, 0).toUtc();

final DateTime _today = DateTime(2026, 11, 23);
final DateTime _tomorrow = DateTime(2026, 11, 24);

/// The shared schemas, keyed the way `$ref` addresses them
/// (`test/wear_exercise_list_wiring_test.dart` `_validator`).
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

/// One catalog exercise of the fixtures: `r1`, `r2` — every one loggable as
/// sets/reps/load (`test/wear_exercise_list_wiring_test.dart` `_exercise`).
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

/// The routines catalog of the wiring test (S-31211): one routine whose single
/// effort is on `r2`, and a fallback list that names `r1` and `r2`. The
/// protocol refuses a `routines_down` that does not list every exercise its
/// routines reference. [count] routines carry the same single effort, so the
/// fallback list covers them all unchanged.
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

/// A later view of the routines that holds none of them, with the same
/// fallback list (S-31315: the phone has stopped syncing the routine the
/// wrist's screen is showing).
Map<String, Object?> _routinesDownEmpty() => <String, Object?>{
  'protocolVersion': 1,
  'messageId': 'msg-routines-empty',
  'type': 'routines_down',
  'origin': 'phone',
  'sentAt': '2026-11-23T09:30:00Z',
  'payload': <String, Object?>{
    'generatedAt': '2026-11-23T09:30:00Z',
    'routines': <Object?>[],
    'fallbackExercises': <Object?>[
      _exercise('r1', 'Runner One'),
      _exercise('r2', 'Runner Two'),
    ],
  },
};

/// One `planned_down` envelope: one frame, never batched
/// (`test/wear_planned_down_test.dart` `_plannedEnvelope`).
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

/// One harness: the store, the engine, the paths over them, and everything
/// each has reported. The envelopes are applied to the paths BEFORE the first
/// `pumpWidget`, so the screen draws the state the scenario names.
class _Harness {
  final InMemoryWatchSessionStore store = InMemoryWatchSessionStore();
  final List<Map<String, Object?>> frames = <Map<String, Object?>>[];
  final List<WatchSessionRecord> started = <WatchSessionRecord>[];
  late final WatchSessionEngine engine;
  late final WatchSessionStartPaths paths;

  _Harness() {
    DateTime clock() => _now;
    engine = WatchSessionEngine(
      store,
      validator: _validator(),
      clock: clock,
      onEmit: frames.add,
    );
    paths = WatchSessionStartPaths(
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
        onRequestSync: () {},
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

/// Scrolls [target] into the list's viewport and then fully on screen: the
/// grid sits first (plan 314), so the routines and the notice sit below the
/// 192 dp fold until they are scrolled to.
Future<void> _reveal(WidgetTester tester, Finder target) async {
  for (var i = 0; i < 30 && target.evaluate().isEmpty; i++) {
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -60));
    await tester.pump();
  }
  await tester.ensureVisible(target);
  await tester.pump();
}

/// Taps and then lets the FakeAsync clock flush the awaits the tap started
/// (a store append, a route push or pop).
Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('S-31310 800x600 one planned plan: its button sits above the '
      'routines and starts it', (tester) async {
    final h = _Harness();
    await h.applyRoutines();
    await h.applyPlans([
      _plan(
        'pl-push',
        'Push today',
        _today,
        routineTemplateId: 'routine-runners',
      ),
    ]);
    await _open(tester, h: h);

    expect(tester.takeException(), isNull);
    expect(find.text('Runners'), findsOneWidget);
    // The grid is first now (plan 314): the planned button sits below it,
    // above the first routine.
    expect(
      tester.getTopLeft(find.text('Cardio')).dy,
      lessThan(tester.getTopLeft(find.text('Push today')).dy),
    );
    expect(
      tester.getTopLeft(find.text('Push today')).dy,
      lessThan(tester.getTopLeft(find.text('Runners')).dy),
    );

    await _tap(tester, _button('Push today'));

    expect(h.started, hasLength(1));
    expect(
      [for (final slot in h.started.single.exercises) slot['exerciseId']],
      ['r2'],
    );
    final startedFrames = _startedFrames(h.frames);
    expect(startedFrames, hasLength(1));
    expect(
      (startedFrames.single['payload']!
          as Map<String, Object?>)['plannedSessionId'],
      'pl-push',
    );
  });

  testWidgets('S-31310 192x192 the planned button is on screen and starts '
      'it', (tester) async {
    final h = _Harness();
    await h.applyRoutines();
    await h.applyPlans([
      _plan(
        'pl-push',
        'Push today',
        _today,
        routineTemplateId: 'routine-runners',
      ),
    ]);
    await _open(tester, h: h, width: 192, height: 192);

    expect(tester.takeException(), isNull);
    expect(find.text('Push today'), findsOneWidget);

    await _tap(tester, _button('Push today'));

    expect(h.started, hasLength(1));
    expect(
      [for (final slot in h.started.single.exercises) slot['exerciseId']],
      ['r2'],
    );
    expect(_startedFrames(h.frames), hasLength(1));
    expect(
      (_startedFrames(h.frames).single['payload']!
          as Map<String, Object?>)['plannedSessionId'],
      'pl-push',
    );
  });

  testWidgets('S-31311 800x600 several plans: the Planned button opens the '
      'picker in name order and a pick starts that plan', (tester) async {
    final h = _Harness();
    await h.applyRoutines();
    await h.applyPlans([
      _plan('pl-zeta', 'Zeta', _today, routineTemplateId: 'routine-runners'),
      _plan('pl-alpha', 'Alpha', _today, routineTemplateId: 'routine-runners'),
    ]);
    await _open(tester, h: h);

    expect(find.text(WatchStartScreen.plannedLabel), findsOneWidget);
    expect(find.text('Zeta'), findsNothing);
    expect(find.text('Alpha'), findsNothing);

    await _tap(tester, _button(WatchStartScreen.plannedLabel));

    expect(find.text(WatchPlannedPickerScreen.title), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Alpha')).dy,
      lessThan(tester.getTopLeft(find.text('Zeta')).dy),
    );

    await _tap(tester, _button('Alpha'));

    expect(find.byType(WatchPlannedPickerScreen), findsNothing);
    expect(h.started, hasLength(1));
    final startedFrames = _startedFrames(h.frames);
    expect(startedFrames, hasLength(1));
    expect(
      (startedFrames.single['payload']!
          as Map<String, Object?>)['plannedSessionId'],
      'pl-alpha',
    );
  });

  testWidgets('S-31311 800x600 backing out of the picker starts nothing', (
    tester,
  ) async {
    final h = _Harness();
    await h.applyRoutines();
    await h.applyPlans([
      _plan('pl-zeta', 'Zeta', _today, routineTemplateId: 'routine-runners'),
      _plan('pl-alpha', 'Alpha', _today, routineTemplateId: 'routine-runners'),
    ]);
    await _open(tester, h: h);

    await _tap(tester, _button(WatchStartScreen.plannedLabel));
    expect(find.text(WatchPlannedPickerScreen.title), findsOneWidget);

    Navigator.of(
      tester.element(find.text(WatchPlannedPickerScreen.title)),
    ).pop();
    await tester.pumpAndSettle();

    expect(find.byType(WatchPlannedPickerScreen), findsNothing);
    expect(h.started, isEmpty);
    expect(_startedFrames(h.frames), isEmpty);
    expect(h.engine.session, isNull);
  });

  testWidgets('S-31312 800x600 no plans: no planned button at all', (
    tester,
  ) async {
    final h = _Harness();
    await h.applyRoutines();
    await _open(tester, h: h);

    expect(tester.takeException(), isNull);
    expect(find.text(WatchStartScreen.plannedLabel), findsNothing);
    expect(find.text('Push today'), findsNothing);
  });

  testWidgets('S-31312 800x600 a plan for tomorrow is not startable today', (
    tester,
  ) async {
    final h = _Harness();
    await h.applyRoutines();
    await h.applyPlans([
      _plan(
        'pl-tmrw',
        'Push today',
        _tomorrow,
        routineTemplateId: 'routine-runners',
      ),
    ]);
    await _open(tester, h: h);

    expect(tester.takeException(), isNull);
    expect(find.text(WatchStartScreen.plannedLabel), findsNothing);
    expect(find.text('Push today'), findsNothing);
  });

  testWidgets('S-31312 800x600 a plan whose routine the wrist does not hold '
      'shows no button', (tester) async {
    final h = _Harness();
    await h.applyRoutines();
    await h.applyPlans([
      _plan(
        'pl-missing',
        'Push today',
        _today,
        routineTemplateId: 'tpl-missing',
      ),
    ]);
    await _open(tester, h: h);

    expect(tester.takeException(), isNull);
    expect(find.text(WatchStartScreen.plannedLabel), findsNothing);
    expect(find.text('Push today'), findsNothing);
    expect(find.text('Runners'), findsOneWidget, reason: 'the routine stays');
  });

  testWidgets('S-31313 800x600 a free plan starts an empty session and lands '
      'on the exercise picker', (tester) async {
    final h = _Harness();
    await h.applyRoutines();
    await h.applyPlans([_plan('pl-hill', 'Hill sprints', _today)]);
    await _open(tester, h: h);

    await _tap(tester, _button('Hill sprints'));

    expect(find.byType(WatchExercisePickerScreen), findsOneWidget);
    final session = h.engine.session;
    expect(session, isNotNull);
    expect(session!.exercises, isEmpty);
    final startedFrames = _startedFrames(h.frames);
    expect(startedFrames, hasLength(1));
    final payload = startedFrames.single['payload']! as Map<String, Object?>;
    expect(payload['plannedSessionId'], 'pl-hill');
    expect(payload, isNot(contains('routineTemplateId')));

    await _tap(tester, _button('Runner One'));

    expect(h.started, hasLength(1));
    expect(
      [for (final slot in h.started.single.exercises) slot['exerciseId']],
      ['r1'],
    );
  });

  testWidgets('S-31314 192x192 one plan among 12 routines: the planned '
      'button is the first item after the grid at 40 dp', (tester) async {
    final h = _Harness();
    await h.applyRoutines(_routinesDown(count: 12));
    await h.applyPlans([
      _plan(
        'pl-push',
        'Push today',
        _today,
        routineTemplateId: 'routine-runners',
      ),
    ]);
    await _open(tester, h: h, width: 192, height: 192);

    expect(tester.takeException(), isNull);
    final rect = tester.getRect(_button('Push today'));
    expect(rect.height, 40);
    expect(rect.top, greaterThanOrEqualTo(WatchStartScreen.compactEdgeInset));
    final gridCell = tester.getRect(
      find
          .ancestor(of: find.text('Isometric'), matching: find.byType(InkWell))
          .first,
    );
    expect(
      rect.top - gridCell.bottom,
      WatchStartScreen.rowGap,
      reason: 'the 4 dp gap below the grid',
    );
    // Bring the planned button's top to the viewport's top edge so the first
    // routine is built in the same frame: the two are then measured together.
    Scrollable.ensureVisible(
      tester.element(_button('Push today')),
      alignment: 0.0,
    );
    await tester.pumpAndSettle();
    final planned = tester.getRect(_button('Push today'));
    final routine = tester.getRect(_button('Runners'));
    expect(routine.top, greaterThan(planned.top));
    expect(
      routine.top - planned.bottom,
      WatchStartScreen.rowGap,
      reason: 'the 4 dp gap to the first routine',
    );
  });

  testWidgets('S-31314 800x600 the planned button is the roomy 56 dp above '
      'the routine list', (tester) async {
    final h = _Harness();
    await h.applyRoutines(_routinesDown(count: 12));
    await h.applyPlans([
      _plan(
        'pl-push',
        'Push today',
        _today,
        routineTemplateId: 'routine-runners',
      ),
    ]);
    await _open(tester, h: h);

    expect(tester.takeException(), isNull);
    final rect = tester.getRect(_button('Push today'));
    expect(rect.height, OmniTheme.buttonPrimaryHeight);
    expect(tester.getTopLeft(_button('Runners')).dy, greaterThan(rect.top));
  });

  testWidgets('S-31315 800x600 a plan whose routine left the watch says so '
      'and starts nothing', (tester) async {
    final h = _Harness();
    await h.applyRoutines();
    await h.applyPlans([
      _plan(
        'pl-gone',
        'Gone soon',
        _today,
        routineTemplateId: 'routine-runners',
      ),
      _plan('pl-free', 'Free day', _today),
    ]);
    await _open(tester, h: h);

    await _tap(tester, _button(WatchStartScreen.plannedLabel));
    expect(find.text(WatchPlannedPickerScreen.title), findsOneWidget);

    await tester.runAsync(() => h.applyRoutines(_routinesDownEmpty()));

    await _tap(tester, _button('Gone soon'));

    expect(find.text(WatchStartScreen.routineMissingLabel), findsOneWidget);
    expect(h.started, isEmpty);
    expect(_startedFrames(h.frames), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('S-31315 192x192 a routine dropped without a rebuild says so '
      'when its button is tapped', (tester) async {
    final h = _Harness();
    await h.applyRoutines();
    await _open(tester, h: h, width: 192, height: 192);

    expect(find.text('Runners'), findsOneWidget);

    await tester.runAsync(() => h.applyRoutines(_routinesDownEmpty()));

    await _tap(tester, _button('Runners'));

    // The notice sits in the list below the routines, so the grid pushes it
    // below the 192 dp fold: scroll it into view before reading it.
    await _reveal(tester, find.text(WatchStartScreen.routineMissingLabel));
    expect(find.text(WatchStartScreen.routineMissingLabel), findsOneWidget);
    expect(h.started, isEmpty);
    expect(_startedFrames(h.frames), isEmpty);
    expect(h.engine.session, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('S-31316 192x192 the picker with 30 plans: 40 dp rows, inset, '
      'and the last row reachable with room below it', (tester) async {
    final h = _Harness();
    await h.applyRoutines();
    await h.applyPlans([
      for (var i = 0; i < 30; i++)
        _plan(
          'p-${i.toString().padLeft(2, '0')}',
          'Plan ${i.toString().padLeft(2, '0')}',
          _today,
        ),
    ]);
    await _open(tester, h: h, width: 192, height: 192);

    expect(find.text(WatchStartScreen.plannedLabel), findsOneWidget);

    await _tap(tester, _button(WatchStartScreen.plannedLabel));

    expect(find.byType(WatchPlannedPickerScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
    final first = tester.getRect(_button('Plan 00'));
    expect(first.height, 40);
    expect(first.top, greaterThanOrEqualTo(WatchStartScreen.compactEdgeInset));

    var lastBottom = 0.0;
    for (var i = 0; i < 60; i++) {
      final lastRow = _button('Plan 29');
      if (lastRow.evaluate().isNotEmpty) {
        final bottom = tester.getRect(lastRow).bottom;
        if (bottom == lastBottom) break;
        lastBottom = bottom;
      }
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
      await tester.pump();
    }

    // The drags past the end stretch the list (Android overscroll): let it
    // settle before measuring.
    await tester.pumpAndSettle();
    expect(_button('Plan 29').evaluate(), isNotEmpty, reason: 'scrolled to it');
    final last = tester.getRect(_button('Plan 29'));
    expect(last.height, 40);
    expect(
      last.bottom,
      lessThanOrEqualTo(192 - WatchStartScreen.compactEdgeInset),
      reason: 'the round bezel leaves room below the last row',
    );
  });

  testWidgets('S-31317 800x600 the three sentences are the Apple wrist\'s '
      'words', (tester) async {
    final h = _Harness();
    await h.applyRoutines();
    await h.applyPlans([
      _plan('pl-zeta', 'Zeta', _today, routineTemplateId: 'routine-runners'),
      _plan('pl-alpha', 'Alpha', _today, routineTemplateId: 'routine-runners'),
    ]);
    await _open(tester, h: h);

    expect(find.text('Planned'), findsOneWidget);

    await _tap(tester, _button('Planned'));

    expect(find.text('Planned workouts'), findsOneWidget);

    await tester.runAsync(() => h.applyRoutines(_routinesDownEmpty()));

    await _tap(tester, _button('Alpha'));

    expect(
      find.text('That routine is no longer on the watch. Tap Sync.'),
      findsOneWidget,
    );
    expect(h.started, isEmpty);
    expect(_startedFrames(h.frames), isEmpty);
    expect(tester.takeException(), isNull);
  });
}
