// The picker draws the phone's recommendation as the two groups Recommended
// and Other, in both layouts, and the pick path is unchanged (plan 315b,
// S-31510..S-31515).
//
// Mock-first: an in-memory store, the protocol's own schemas as the validator,
// and never a real `Future.delayed` inside `testWidgets`. Every state the
// screen reads is arranged with awaits BEFORE the first `pumpWidget`. The
// helpers are the ones `wear_modality_start_screen_test.dart` and
// `wear_exercise_picker_order_test.dart` carry.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omnitrain/core/constants/omni_theme.dart';
import 'package:omnitrain/core/sync_protocol/message_validator.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_records.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/start/watch_exercise_picker.dart';
import 'package:omnitrain/watch/start/watch_session_start_paths.dart';
import 'package:omnitrain/watch/start/watch_start_screen.dart';

/// The wrist's clock: a LOCAL 10:00 converted, so `toLocal()` lands on local
/// 10:00 of 2026-11-23 on every machine.
final DateTime _now = DateTime(2026, 11, 23, 10, 0).toUtc();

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

/// One catalog exercise of the phone's list, with the recommendation only
/// when it has one (the field is omitted otherwise).
Map<String, Object?> _exercise(
  String exerciseId,
  String name,
  List<String> recommendedFor,
) => <String, Object?>{
  'exerciseId': exerciseId,
  'name': name,
  'capabilities': <String>['time'],
  if (recommendedFor.isNotEmpty) 'recommendedFor': recommendedFor,
};

/// One `exercises_down` batch, the shape
/// `watch/sync_protocol/fixtures/valid/exercises_down.json` carries.
Map<String, Object?> _batchEnvelope({
  required List<Map<String, Object?>> exercises,
}) => <String, Object?>{
  'protocolVersion': 1,
  'messageId': 'msg-exercises-v-a-0',
  'type': 'exercises_down',
  'origin': 'phone',
  'sentAt': '2026-01-05T10:00:00Z',
  'payload': <String, Object?>{
    'generatedAt': '2026-01-05T10:00:00Z',
    'catalogVersion': 'v-a',
    'batchIndex': 0,
    'batchCount': 1,
    'totalCount': exercises.length,
    'exercises': exercises,
  },
};

/// The slot of a past or live session: what the wrist's recents are read from
/// and what a workout in progress holds.
Map<String, Object?> _slot(String exerciseId, String name) => <String, Object?>{
  'sessionExerciseId': 'sx-$exerciseId~tok',
  'exerciseId': exerciseId,
  'name': name,
  'capabilities': <String>['sets', 'reps', 'load'],
};

/// The phone's list as one exercises_down batch: id, name, recommendedFor.
/// The fixed four exercises, sent in the phone's own order Bravo, Alpha,
/// Delta, Charlie (the wrist sorts them A to Z); [bravoRecommended] is the
/// S-31512c exception to Bravo's usual `none`.
Future<void> _applyList(
  WatchSessionStartPaths paths,
  Map<String, List<String>> recommended, {
  bool bravoRecommended = false,
}) async {
  List<String> forId(String id) {
    if (id == 'x2' && bravoRecommended) return const ['cardio_endurance'];
    return recommended[id] ?? const [];
  }

  final result = await paths.applyExercisesDown(
    _batchEnvelope(
      exercises: [
        _exercise('x2', 'Bravo', forId('x2')),
        _exercise('x1', 'Alpha', forId('x1')),
        _exercise('x4', 'Delta', forId('x4')),
        _exercise('x3', 'Charlie', forId('x3')),
      ],
    ),
  );
  expect(result.activated, isTrue, reason: 'the single batch activates');
  await paths.restore();
}

/// F1, the default fixture: Alpha is recommended for cardio, Charlie for
/// cardio and sports, Bravo and Delta for nothing.
const Map<String, List<String>> _f1 = {
  'x1': ['cardio_endurance'],
  'x3': ['cardio_endurance', 'sports'],
};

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
}

/// A harness whose store and paths have been restored (both empty until the
/// envelopes below are applied).
Future<_Harness> _ready() async {
  final h = _Harness();
  await h.engine.restore();
  await h.paths.restore();
  return h;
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
      home: WatchStartScreen(paths: h.paths, onSessionStarted: h.started.add),
    ),
  );
  await tester.pump();
}

/// The picker opened on its own, the way the free plan and the menu's
/// Add Exercise reach it.
Future<void> _openPickerDirect(
  WidgetTester tester, {
  required _Harness h,
  bool keepPosition = false,
  double width = 800,
  double height = 600,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(useMaterial3: true, brightness: Brightness.dark),
      home: WatchExercisePickerScreen(
        paths: h.paths,
        keepPosition: keepPosition,
      ),
    ),
  );
  await tester.pump();
}

/// Taps and then lets the FakeAsync clock flush the awaits the tap started
/// (a store append, a route push or pop).
Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// The button that owns a row's label (`wear_exercise_picker_order_test.dart`).
Finder _button(String label) => find.ancestor(
  of: find.text(label),
  matching: find.byWidgetPredicate(
    (widget) => widget is FilledButton || widget is OutlinedButton,
  ),
);

/// The vertical order the texts sit in, strictly top to bottom.
void _expectTopToBottom(WidgetTester tester, List<String> labels) {
  var previous = double.negativeInfinity;
  for (final label in labels) {
    final dy = tester.getTopLeft(find.text(label)).dy;
    expect(
      dy,
      greaterThan(previous),
      reason: '$label below the text before it',
    );
    previous = dy;
  }
}

/// Whether the text's semantics node is spoken as a header.
bool _isHeader(WidgetTester tester, String label) => tester
    .getSemantics(find.text(label))
    .getSemanticsData()
    .flagsCollection
    .isHeader;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('S-31510 800x600 tapping Cardio lists Recommended then Other', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final h = await _ready();
    await _applyList(h.paths, _f1);
    await _open(tester, h: h);

    await _tap(tester, find.text('Cardio'));

    _expectTopToBottom(tester, [
      'Recommended',
      'Alpha',
      'Charlie',
      'Other',
      'Bravo',
      'Delta',
    ]);
    expect(_isHeader(tester, 'Recommended'), isTrue);
    expect(_isHeader(tester, 'Other'), isTrue);
    expect(
      _isHeader(tester, 'Alpha'),
      isFalse,
      reason: 'a row is not a header',
    );
    // The mutant this file guards: `_items`' `compact` flag dropped to true
    // would draw these roomy rows at the compact 40 dp height.
    expect(
      tester.getRect(_button('Alpha')).height,
      OmniTheme.buttonPrimaryHeight,
    );
    expect(
      tester.getRect(_button('Delta')).height,
      OmniTheme.buttonPrimaryHeight,
    );
    expect(tester.takeException(), isNull);
    handle.dispose();
  });

  for (final (String id, double side) in const [('a', 192.0), ('b', 227.0)]) {
    testWidgets(
      'S-31511$id ${side.round()}x${side.round()} the same list on a small '
      'round watch',
      (tester) async {
        final h = await _ready();
        await _applyList(h.paths, _f1);
        h.paths.phoneReachable = true;
        await _open(tester, h: h, width: side, height: side);

        await _tap(tester, find.text('Cardio'));

        expect(tester.takeException(), isNull);
        final recommendedTop = tester.getTopLeft(find.text('Recommended')).dy;
        expect(
          recommendedTop,
          greaterThanOrEqualTo(WatchStartScreen.compactEdgeInset),
        );
        expect(
          tester.getTopLeft(find.text('Alpha')).dy,
          greaterThan(recommendedTop),
        );
        expect(
          tester.getTopLeft(find.text('Charlie')).dy,
          greaterThan(tester.getTopLeft(find.text('Alpha')).dy),
        );
        // The compact rows at the compact height (not measured after the
        // scroll below: the list may have disposed the row by then).
        expect(tester.getRect(_button('Alpha')).height, 40);

        // Scrolled to its end: Delta and the hint are on screen, the hint
        // below the last row.
        final delta = find.text('Delta');
        final hint = find.byType(SearchOnPhoneHint);
        final scrollable = find.byType(Scrollable).first;
        for (var i = 0; i < 40; i++) {
          await tester.drag(scrollable, const Offset(0, -300));
          await tester.pumpAndSettle();
          final deltaRect = tester.getRect(delta);
          if (deltaRect.bottom <= side && tester.getRect(hint).bottom <= side) {
            break;
          }
        }
        expect(
          tester.getRect(delta).bottom,
          lessThanOrEqualTo(side),
          reason: 'Delta ends on screen',
        );
        expect(
          tester.getTopLeft(hint).dy,
          greaterThanOrEqualTo(tester.getBottomRight(delta).dy),
          reason: 'the hint sits below the last exercise row',
        );
        expect(
          tester.getRect(hint).bottom,
          lessThanOrEqualTo(side),
          reason: 'the hint ends on screen',
        );

        // Back at the top: Other has been passed between Charlie and Bravo.
        await tester.drag(scrollable, const Offset(0, 300));
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(find.text('Charlie')).dy,
          lessThan(tester.getTopLeft(find.text('Other')).dy),
        );
        expect(
          tester.getTopLeft(find.text('Other')).dy,
          lessThan(tester.getTopLeft(find.text('Bravo')).dy),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('S-31512a Sports lists only what the phone recommends first', (
    tester,
  ) async {
    final h = await _ready();
    await _applyList(h.paths, _f1);
    await _open(tester, h: h);

    await _tap(tester, find.text('Sports'));

    _expectTopToBottom(tester, [
      'Recommended',
      'Charlie',
      'Other',
      'Alpha',
      'Bravo',
      'Delta',
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('S-31512b a modality nobody is recommended for gets no header', (
    tester,
  ) async {
    final h = await _ready();
    await _applyList(h.paths, _f1);
    await _open(tester, h: h);

    await _tap(tester, find.text('Isometric'));

    expect(find.text('Recommended'), findsNothing);
    expect(find.text('Other'), findsNothing);
    _expectTopToBottom(tester, ['Alpha', 'Bravo', 'Charlie', 'Delta']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('S-31512c all four recommended for the modality gets no header', (
    tester,
  ) async {
    final h = await _ready();
    await _applyList(h.paths, const {
      'x1': ['cardio_endurance'],
      'x2': ['cardio_endurance'],
      'x3': ['cardio_endurance'],
      'x4': ['cardio_endurance'],
    }, bravoRecommended: true);
    await _open(tester, h: h);

    await _tap(tester, find.text('Cardio'));

    expect(find.text('Recommended'), findsNothing);
    expect(find.text('Other'), findsNothing);
    _expectTopToBottom(tester, ['Alpha', 'Bravo', 'Charlie', 'Delta']);
    expect(tester.takeException(), isNull);
  });

  testWidgets("S-31512d a free plan's picker has no modality and no header", (
    tester,
  ) async {
    final h = await _ready();
    await _applyList(h.paths, _f1);
    await h.engine.createSession(modality: null);
    await _openPickerDirect(tester, h: h);

    expect(find.text('Recommended'), findsNothing);
    expect(find.text('Other'), findsNothing);
    _expectTopToBottom(tester, ['Alpha', 'Bravo', 'Charlie', 'Delta']);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'S-31513 Add Exercise in a workout with a modality groups by it',
    (tester) async {
      final h = await _ready();
      await _applyList(h.paths, const {
        'x1': ['resistance_lifting'],
        'x3': ['resistance_lifting'],
      });
      await h.engine.createSession(
        modality: 'resistance_lifting',
        exercises: [_slot('x5', 'Echo')],
      );
      await _openPickerDirect(tester, h: h, keepPosition: true);

      _expectTopToBottom(tester, [
        'Recommended',
        'Alpha',
        'Charlie',
        'Other',
        'Bravo',
        'Delta',
      ]);

      await _tap(tester, find.text('Charlie'));

      final session = h.engine.session!;
      expect(session.exercises, hasLength(2));
      expect(session.exercises.last['exerciseId'], 'x3');
      expect(
        session.currentExerciseIndex,
        0,
        reason: 'keepPosition keeps the user on their exercise',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('S-31514 a pick in the Recommended group starts the workout', (
    tester,
  ) async {
    final h = await _ready();
    await _applyList(h.paths, _f1);
    await _open(tester, h: h);

    await _tap(tester, find.text('Cardio'));
    await _tap(tester, find.text('Charlie'));

    expect(h.started, hasLength(1));
    final session = h.started.single;
    expect(session.modality, 'cardio_endurance');
    expect(session.exercises, hasLength(1));
    expect(session.exercises.single['exerciseId'], 'x3');
    expect(session.exercises.single['effortKind'], 'timed');
    expect(find.byType(WatchExercisePickerScreen), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('S-31514b a pick in the Other group starts it too', (
    tester,
  ) async {
    final h = await _ready();
    await _applyList(h.paths, _f1);
    await _open(tester, h: h);

    await _tap(tester, find.text('Cardio'));
    await _tap(tester, find.text('Bravo'));

    expect(h.started, hasLength(1));
    expect(h.started.single.exercises, hasLength(1));
    expect(h.started.single.exercises.single['exerciseId'], 'x2');
    expect(h.started.single.exercises.single['effortKind'], 'timed');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'S-31515 a recent exercise sits in the group the phone put it in',
    (tester) async {
      final h = await _ready();
      await _applyList(h.paths, _f1);
      await h.engine.createSession(
        modality: null,
        exercises: [_slot('x1', 'Alpha')],
      );
      await h.engine.abandonSession();
      await h.paths.restore();
      await _open(tester, h: h);

      await _tap(tester, find.text('Cardio'));

      _expectTopToBottom(tester, [
        'Recommended',
        'Alpha',
        'Charlie',
        'Other',
        'Bravo',
        'Delta',
      ]);
      expect(tester.takeException(), isNull);
    },
  );
}
