// The picker's order and its compact layout (plan 312b, S-31226..S-31230).
//
// Mock-first: an in-memory store, the protocol's own schemas as the validator,
// and never a real `Future.delayed` inside `testWidgets`. Every state the
// screen reads is arranged with awaits BEFORE the first `pumpWidget`.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/constants/omni_theme.dart';
import 'package:omnitrain/core/sync_protocol/message_validator.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/start/watch_exercise_picker.dart';
import 'package:omnitrain/watch/start/watch_routine_catalog.dart';
import 'package:omnitrain/watch/start/watch_session_start_paths.dart';
import 'package:omnitrain/watch/start/watch_start_screen.dart';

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

Map<String, Object?> _exercise(String exerciseId, String name) =>
    <String, Object?>{
      'exerciseId': exerciseId,
      'name': name,
      'capabilities': <String>['sets', 'reps', 'load'],
    };

/// The phone's compact catalog: `Ex 00`..`Ex 59` on ids `x00`..`x59`.
List<Map<String, Object?>> _phoneList(int count) => <Map<String, Object?>>[
  for (var i = 0; i < count; i++)
    _exercise(
      'x${i.toString().padLeft(2, '0')}',
      'Ex ${i.toString().padLeft(2, '0')}',
    ),
];

/// One `exercises_down` batch, the shape
/// `watch/sync_protocol/fixtures/valid/exercises_down.json` carries.
Map<String, Object?> _batchEnvelope({
  required String version,
  required int index,
  required int batchCount,
  required int totalCount,
  required String generatedAt,
  required List<Map<String, Object?>> exercises,
}) => <String, Object?>{
  'protocolVersion': 1,
  'messageId': 'msg-exercises-$version-$index',
  'type': 'exercises_down',
  'origin': 'phone',
  'sentAt': generatedAt,
  'payload': <String, Object?>{
    'generatedAt': generatedAt,
    'catalogVersion': version,
    'batchIndex': index,
    'batchCount': batchCount,
    'totalCount': totalCount,
    'exercises': exercises,
  },
};

/// A routine catalog whose single effort and fallback list carry `r1`
/// `Aardvark`. The protocol refuses a `routines_down` that does not list every
/// exercise its routines reference, so the effort's exercise is in the
/// fallback.
Map<String, Object?> _routinesDown() => <String, Object?>{
  'protocolVersion': 1,
  'messageId': 'msg-routines-p312b',
  'type': 'routines_down',
  'origin': 'phone',
  'sentAt': '2026-01-05T09:00:00Z',
  'payload': <String, Object?>{
    'generatedAt': '2026-01-05T09:00:00Z',
    'routines': <Object?>[
      <String, Object?>{
        'routineId': 'routine-aardvarks',
        'name': 'Aardvarks',
        'updatedAt': '2026-01-05T09:00:00Z',
        'segments': <Object?>[
          <String, Object?>{
            'segmentId': 'seg-aardvarks',
            'name': 'Main',
            'efforts': <Object?>[
              <String, Object?>{
                'effortId': 'eff-r1',
                'exerciseId': 'r1',
                'exerciseName': 'Aardvark',
                'effortKind': 'set',
                'capabilities': <String>['sets', 'reps', 'load'],
                'targets': <String, Object?>{'sets': 3, 'reps': 5},
              },
            ],
          },
        ],
      },
    ],
    'fallbackExercises': <Object?>[_exercise('r1', 'Aardvark')],
  },
};

/// The slot of a past session, what the wrist's recents are read from after a
/// relaunch.
Map<String, Object?> _slot(String exerciseId, String name) => <String, Object?>{
  'sessionExerciseId': 'sx-$exerciseId~tok',
  'exerciseId': exerciseId,
  'name': name,
  'capabilities': <String>['sets', 'reps', 'load'],
};

/// Applies the phone's list in `batchCount` batches in the order given.
Future<void> _applyBatches(
  WatchSessionStartPaths paths,
  List<Map<String, Object?>> exercises, {
  required int batchCount,
  String version = 'v-a',
}) async {
  final per = (exercises.length + batchCount - 1) ~/ batchCount;
  for (var i = 0; i < batchCount; i++) {
    final result = await paths.applyExercisesDown(
      _batchEnvelope(
        version: version,
        index: i,
        batchCount: batchCount,
        totalCount: exercises.length,
        generatedAt: '2026-01-05T10:00:00Z',
        exercises: exercises.skip(i * per).take(per).toList(),
      ),
    );
    expect(result.stored, isTrue, reason: 'batch $i stored');
    expect(
      result.activated,
      i == batchCount - 1,
      reason: 'batch $i of $batchCount activation',
    );
  }
}

class _Harness {
  const _Harness(this.engine, this.paths);

  final WatchSessionEngine engine;
  final WatchSessionStartPaths paths;
}

/// The picker open at [side] x [side] over an arranged state: sizes the
/// surface, applies the batches and any catalog, starts the session the brief
/// names, and pumps once. No real time passes.
Future<_Harness> _openPicker(
  WidgetTester tester, {
  required double side,
  required List<Map<String, Object?>> exercises,
  required int batchCount,
  bool phoneReachable = false,
  Map<String, Object?>? recentSlot,
  Map<String, Object?>? routinesDown,
  bool startSession = false,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = Size(side, side);
  addTearDown(tester.view.reset);

  final store = InMemoryWatchSessionStore();
  final engine = WatchSessionEngine(store);
  final paths = WatchSessionStartPaths(
    engine: engine,
    store: store,
    validator: _validator(),
  );
  await engine.restore();
  await paths.restore();

  if (recentSlot != null) {
    await engine.createSession(modality: null, exercises: [recentSlot]);
  } else if (startSession) {
    await engine.createSession(modality: null);
  }
  if (routinesDown != null) {
    expect((await paths.applyRoutinesDown(routinesDown)).applied, isTrue);
  }
  if (exercises.isNotEmpty) {
    await _applyBatches(paths, exercises, batchCount: batchCount);
  }
  await paths.restore();

  paths.phoneReachable = phoneReachable;

  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(useMaterial3: true, brightness: Brightness.dark),
      home: WatchExercisePickerScreen(paths: paths),
    ),
  );
  await tester.pump();
  return _Harness(engine, paths);
}

Finder _button(String label) => find.ancestor(
  of: find.text(label),
  matching: find.byWidgetPredicate(
    (widget) => widget is FilledButton || widget is OutlinedButton,
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'S-31226 addableExercises is A to Z by lowercase name, id as the tie '
    'break, unmodifiable, and recents stay first in fallbackExercises',
    () async {
      final store = InMemoryWatchSessionStore();
      final engine = WatchSessionEngine(store);
      final paths = WatchSessionStartPaths(
        engine: engine,
        store: store,
        validator: _validator(),
      );
      await engine.restore();
      await paths.restore();

      // The phone's own order: nothing about it decides where an exercise sits.
      expect(
        (await paths.applyExercisesDown(
          _batchEnvelope(
            version: 'v-a',
            index: 0,
            batchCount: 1,
            totalCount: 4,
            generatedAt: '2026-01-05T10:00:00Z',
            exercises: [
              _exercise('e0', 'cherry'),
              _exercise('e3', 'Banana'),
              _exercise('e2', 'apple'),
              _exercise('e1', 'Apple'),
            ],
          ),
        )).activated,
        isTrue,
      );

      // apple(e2) and Apple(e1) tie on the lowercase name; the id breaks it.
      expect(paths.addableExercises.map((exercise) => exercise.exerciseId), [
        'e1',
        'e2',
        'e3',
        'e0',
      ]);
      expect(
        () => paths.addableExercises.add(
          WatchCatalogExercise(
            exerciseId: 'z1',
            name: 'Zed',
            capabilities: const ['sets', 'reps', 'load'],
          ),
        ),
        throwsUnsupportedError,
        reason: 'a caller cannot mutate the wrist\'s list',
      );

      // A stored session that used cherry: the recents still lead the fallback,
      // while the picker's list keeps its own A-to-Z order.
      await engine.createSession(
        modality: null,
        exercises: <Map<String, Object?>>[_slot('e0', 'cherry')],
      );
      await paths.restore();
      expect(paths.fallbackExercises.first.exerciseId, 'e0');
      expect(paths.addableExercises.map((exercise) => exercise.exerciseId), [
        'e1',
        'e2',
        'e3',
        'e0',
      ]);
    },
  );

  testWidgets('S-31227 800x600 the picker lists the whole list A to Z, the '
      'recent and the phone\'s order decide nothing', (tester) async {
    final harness = await _openPicker(
      tester,
      side: 800,
      exercises: [
        _exercise('e3', 'Charlie'),
        _exercise('e1', 'Alpha'),
        _exercise('e2', 'Bravo'),
      ],
      batchCount: 1,
      recentSlot: _slot('e3', 'Charlie'),
      routinesDown: _routinesDown(),
    );
    expect(harness.paths.addableExercises.map((e) => e.exerciseId), [
      'r1',
      'e1',
      'e2',
      'e3',
    ]);

    final aardvark = tester.getTopLeft(find.text('Aardvark')).dy;
    final alpha = tester.getTopLeft(find.text('Alpha')).dy;
    final bravo = tester.getTopLeft(find.text('Bravo')).dy;
    final charlie = tester.getTopLeft(find.text('Charlie')).dy;
    // The ladder's own exercise leads as a prominent row (plan 340 D-34008)
    // and the A-to-Z list below it no longer offers Charlie again.
    expect(charlie, lessThan(aardvark));
    expect(
      find.ancestor(
        of: find.text('Charlie'),
        matching: find.byType(FilledButton),
      ),
      findsOneWidget,
      reason: 'the ladder row is the prominent one',
    );
    expect(find.text('Charlie'), findsOneWidget, reason: 'offered once');
    expect(aardvark, lessThan(alpha));
    expect(alpha, lessThan(bravo));
    expect(tester.takeException(), isNull);
  });

  for (final side in const [192.0, 227.0]) {
    testWidgets('S-31228 ${side.round()}dp the compact picker is one scrolling '
        'list of 40 dp rows, the hint last', (tester) async {
      await _openPicker(
        tester,
        side: side,
        exercises: _phoneList(60),
        batchCount: 2,
        phoneReachable: true,
        startSession: true,
      );

      expect(tester.takeException(), isNull);
      final first = tester.getRect(_button('Ex 00'));
      expect(first.height, 40);
      expect(
        first.top,
        greaterThanOrEqualTo(WatchStartScreen.compactEdgeInset),
        reason: 'clear of the round bezel',
      );
      expect(first.left, 8);
      expect(first.right, side - 8);
      expect(first.bottom, lessThanOrEqualTo(side));
      expect(
        tester.getRect(_button('Ex 01')).top - first.bottom,
        4,
        reason: 'the 4 dp row gap',
      );
      expect(
        find.text(SearchOnPhoneHint.label),
        findsNothing,
        reason: 'the hint is the list\'s last item, not pinned above the rows',
      );

      final hint = find.text(SearchOnPhoneHint.label);
      for (var i = 0; i < 80 && hint.evaluate().isEmpty; i++) {
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
        await tester.pump();
      }
      expect(hint, findsOneWidget);
      final lastRow = tester.getRect(_button('Ex 59'));
      expect(
        tester.getTopLeft(hint).dy,
        greaterThanOrEqualTo(lastRow.bottom),
        reason: 'the hint sits below the last exercise',
      );
      expect(
        tester.getRect(hint).bottom,
        lessThanOrEqualTo(side - WatchStartScreen.compactEdgeInset),
        reason: 'clear of the round bezel at the bottom',
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('S-31229 regression guard 800x600 the roomy picker keeps its '
      '56 dp rows and the pinned hint below them', (tester) async {
    await _openPicker(
      tester,
      side: 800,
      exercises: _phoneList(60),
      batchCount: 2,
      phoneReachable: true,
      startSession: true,
    );

    expect(tester.takeException(), isNull);
    expect(
      tester.getRect(_button('Ex 00')).height,
      OmniTheme.buttonPrimaryHeight,
    );
    final hint = find.text(SearchOnPhoneHint.label);
    expect(hint, findsOneWidget, reason: 'pinned: on screen without scrolling');
    final rows = tester
        .widgetList<WatchUtilityButton>(find.byType(WatchUtilityButton))
        .toList();
    expect(rows, isNotEmpty);
    final lastBottom = tester.getRect(find.byWidget(rows.last)).bottom;
    expect(
      tester.getTopLeft(hint).dy,
      greaterThanOrEqualTo(lastBottom),
      reason: 'the hint is below the last visible exercise row',
    );
  });

  testWidgets('S-31230 192dp a compact row still adds the pick', (
    tester,
  ) async {
    final harness = await _openPicker(
      tester,
      side: 192,
      exercises: _phoneList(60),
      batchCount: 2,
      phoneReachable: true,
      startSession: true,
    );

    await tester.tap(_button('Ex 00'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final exercises = harness.engine.session!.exercises;
    expect(exercises, hasLength(1));
    expect(exercises.single['exerciseId'], 'x00');
  });

  testWidgets('S-31230 192dp no exercises: the empty sentence and the hint '
      'stay in their Column', (tester) async {
    await _openPicker(
      tester,
      side: 192,
      exercises: const [],
      batchCount: 1,
      phoneReachable: true,
    );

    expect(tester.takeException(), isNull);
    expect(
      find.text('No exercises yet. Search on the phone and send one over.'),
      findsOneWidget,
    );
    expect(find.text(SearchOnPhoneHint.label), findsOneWidget);
  });
}
