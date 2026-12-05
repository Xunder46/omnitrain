// A round Wear watch keeps its lists and fitted screens inside the circle
// (plan 353c, S-35320..S-35323). Square or unknown screens are unchanged.
//
// Mock-first: an in-memory store, no real `Future.delayed`. The screens draw
// with Roboto, the font a Wear watch draws with, loaded from the SDK: the test
// font is taller and would put the rows where the watch never shows them.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omnitrain/watch/logging/watch_effort_rating_screen.dart';
import 'package:omnitrain/watch/logging/watch_effort_rating_state.dart';
import 'package:omnitrain/watch/logging/watch_workout_summary.dart';
import 'package:omnitrain/watch/logging/watch_workout_summary_screen.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/start/watch_phone_preferences.dart';
import 'package:omnitrain/watch/widgets/watch_controls.dart';
import 'package:omnitrain/watch/widgets/watch_screen_shape.dart';

const double _side = 192;
const Offset _face = Offset(_side / 2, _side / 2);

Future<void> _open(WidgetTester tester, Widget home, {bool? round}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(_side, _side);
  addTearDown(tester.view.reset);
  final app = MaterialApp(
    theme: ThemeData(useMaterial3: true, brightness: Brightness.dark),
    home: home,
  );
  await tester.pumpWidget(
    round == null ? app : WatchScreenShape(isRound: round, child: app),
  );
  await tester.pump();
}

/// Every corner of [rect] is inside the 192 dp face.
void _insideFace(Rect rect, String what) {
  for (final corner in [
    rect.topLeft,
    rect.topRight,
    rect.bottomLeft,
    rect.bottomRight,
  ]) {
    expect(
      (corner - _face).distance,
      lessThanOrEqualTo(_side / 2 + 0.5),
      reason: '$what corner $corner is inside the circle',
    );
  }
}

WatchWorkoutSummary _summary() => WatchWorkoutSummary(
  sessionId: 'session-1',
  startedAt: DateTime.utc(2026, 12, 1, 10),
  endedAt: DateTime.utc(2026, 12, 1, 10, 0, 27),
  effortCount: 1,
  allSets: true,
  averageBpm: null,
);

WatchEffortRatingState _rating() {
  final store = InMemoryWatchSessionStore();
  final engine = WatchSessionEngine(store, onEmit: (_) {});
  return WatchEffortRatingState(
    engine: engine,
    store: store,
    preferences: WatchPhonePreferences(store: store),
  );
}

/// Loads the SDK's Roboto under the name Material asks for on Android.
Future<void> _loadRoboto() async {
  final root = Platform.environment['FLUTTER_ROOT'];
  expect(root, isNotNull, reason: 'flutter test sets FLUTTER_ROOT');
  final fonts = Directory('$root/bin/cache/artifacts/material_fonts');
  final loader = FontLoader('Roboto');
  for (final name in [
    'roboto-regular.ttf',
    'roboto-medium.ttf',
    'roboto-bold.ttf',
  ]) {
    final file = File('${fonts.path}/$name');
    expect(file.existsSync(), isTrue, reason: '$name ships with the SDK');
    loader.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
  }
  await loader.load();
}

void main() {
  setUpAll(_loadRoboto);

  group('S-35320 the round list padding', () {
    testWidgets('round: 10 dp sides and 28 dp ends at 192', (tester) async {
      late EdgeInsets padding;
      late EdgeInsets lessOutside;
      await _open(
        tester,
        Builder(
          builder: (context) {
            padding = WatchRoundInset.listPadding(
              context,
              base: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            );
            lessOutside = WatchRoundInset.listPadding(
              context,
              alreadyHorizontal: 8,
              alreadyVertical: 4,
            );
            return const SizedBox();
          },
        ),
        round: true,
      );
      expect(padding.left, closeTo(10, 0.1));
      expect(padding.right, closeTo(10, 0.1));
      expect(padding.top, closeTo(28.1, 0.1));
      expect(padding.bottom, closeTo(28.1, 0.1));
      expect(lessOutside.left, closeTo(2, 0.1));
      expect(lessOutside.top, closeTo(24.1, 0.1));
    });

    for (final round in <bool?>[false, null]) {
      testWidgets('shape ${round ?? 'unknown'}: the base, unchanged', (
        tester,
      ) async {
        late EdgeInsets padding;
        const base = EdgeInsets.symmetric(horizontal: 8, vertical: 4);
        await _open(
          tester,
          Builder(
            builder: (context) {
              padding = WatchRoundInset.listPadding(context, base: base);
              return const SizedBox();
            },
          ),
          round: round,
        );
        expect(padding, base);
      });
    }
  });

  group('S-35321 the workout summary', () {
    testWidgets('round: the title starts inside, Done inside the circle', (
      tester,
    ) async {
      await _open(
        tester,
        WatchWorkoutSummaryScreen(summary: _summary(), onDone: () {}),
        round: true,
      );
      final done = tester.getRect(
        find.byKey(WatchWorkoutSummaryScreen.doneKey),
      );
      expect(done.center.dx, closeTo(96, 0.5));
      expect(done.width, closeTo(_side - 2 * 28.1, 0.5));
      _insideFace(done, 'Done');
      final title = tester.getRect(find.text('Workout done'));
      expect(title.top, greaterThanOrEqualTo(28));
    });

    testWidgets('square: Done keeps the full width', (tester) async {
      await _open(
        tester,
        WatchWorkoutSummaryScreen(summary: _summary(), onDone: () {}),
        round: false,
      );
      final done = tester.getRect(
        find.byKey(WatchWorkoutSummaryScreen.doneKey),
      );
      expect(done.width, closeTo(_side - 16, 0.5));
    });
  });

  group('S-35322 the effort rating', () {
    testWidgets('round: centred, every number and Confirm inside the circle', (
      tester,
    ) async {
      await _open(
        tester,
        WatchEffortRatingScreen(state: _rating()),
        round: true,
      );
      final confirm = tester.getRect(
        find.widgetWithText(FilledButton, 'Confirm'),
      );
      expect(confirm.center.dx, closeTo(96, 0.5));
      _insideFace(confirm, 'Confirm');
      for (final value in ['1', '2', '3', '4', '5']) {
        _insideFace(tester.getRect(find.text(value)), 'number $value');
      }
      _insideFace(
        tester.getRect(
          find.ancestor(
            of: find.text('1'),
            matching: find.byType(OutlinedButton),
          ),
        ),
        'the 1 box',
      );
      _insideFace(
        tester.getRect(
          find.ancestor(
            of: find.text('5'),
            matching: find.byType(OutlinedButton),
          ),
        ),
        'the 5 box',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('square: Confirm keeps the full width', (tester) async {
      await _open(
        tester,
        WatchEffortRatingScreen(state: _rating()),
        round: false,
      );
      final confirm = tester.getRect(
        find.widgetWithText(FilledButton, 'Confirm'),
      );
      expect(confirm.width, closeTo(_side - 16, 0.5));
    });
  });
}
