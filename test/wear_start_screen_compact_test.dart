// The Wear Start screen on a small round watch (plan 296, D-29601..D-29604).
//
// Measured before the change with a widget probe at the real sizes: at 192 dp
// the pinned buttons left the routine list zero height, and with Diagnostics
// and the phone in range the column overflowed by 96 px (45 px at 227 dp).
//   S-29601 192 and 227 dp: no overflow, the first routine on screen at 40 dp
//   S-29602 192 dp, nothing synced: the empty sentence, every button reachable
//   S-29603 192 dp: every button scrolls into view and does what it did
//   S-29604 192 dp: the grid first, then the routines, then the buttons
//   S-29605 192 dp: compact buttons are exactly 40 dp and 8 dp from each edge
//   S-29606 300 dp: the roomy layout is unchanged

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/start/watch_exercise_picker.dart';
import 'package:omnitrain/watch/start/watch_routine_catalog.dart';
import 'package:omnitrain/watch/start/watch_session_start_paths.dart';
import 'package:omnitrain/watch/start/watch_start_screen.dart';

class _Paths extends WatchSessionStartPaths {
  _Paths(this._list, {required super.engine, required super.store});

  final List<WatchRoutine> _list;

  @override
  List<WatchRoutine> get routines => _list;
}

WatchRoutine _routine(String name) => WatchRoutine(
  routineId: name,
  name: name,
  updatedAt: DateTime.utc(2026),
  segments: const [],
);

class _Taps {
  int sync = 0;
  int nutrition = 0;
  int diagnostics = 0;
}

Future<_Taps> _open(
  WidgetTester tester,
  double side, {
  int routines = 4,
  bool everything = true,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = Size(side, side);
  addTearDown(tester.view.reset);
  final store = InMemoryWatchSessionStore();
  final engine = WatchSessionEngine(store, onEmit: (_) async {});
  final paths = _Paths(
    [for (var i = 0; i < routines; i++) _routine('Routine $i')],
    engine: engine,
    store: store,
  )..phoneReachable = everything;
  final taps = _Taps();
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(useMaterial3: true, brightness: Brightness.dark),
      home: WatchStartScreen(
        paths: paths,
        onRequestSync: () => taps.sync++,
        onOpenNutrition: () => taps.nutrition++,
        onOpenDiagnostics: everything ? () => taps.diagnostics++ : null,
      ),
    ),
  );
  await tester.pump();
  return taps;
}

Finder _button(String label) => find.ancestor(
  of: find.text(label),
  matching: find.byWidgetPredicate(
    (widget) => widget is FilledButton || widget is OutlinedButton,
  ),
);

/// True when [target] is built and its rect is fully inside the test's window
/// (the list builds cached items too, so "found" does not mean "on screen").
bool _onScreen(WidgetTester tester, Finder target) {
  final hits = target.evaluate();
  if (hits.isEmpty) return false;
  final side = tester.view.physicalSize.height / tester.view.devicePixelRatio;
  final rect = tester.getRect(target);
  return rect.top >= 0 && rect.bottom <= side;
}

/// Scrolls [target] into the list's viewport and then fully on screen: a
/// partly visible button's centre can sit under the bezel and miss a tap.
/// Scrolls down first, then back up, so a target above the current scroll
/// reads again too (the grid sits above the pinned buttons).
Future<void> _reveal(WidgetTester tester, Finder target) async {
  for (var i = 0; i < 30 && !_onScreen(tester, target); i++) {
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -60));
    await tester.pumpAndSettle();
  }
  for (var i = 0; i < 30 && !_onScreen(tester, target); i++) {
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 60));
    await tester.pumpAndSettle();
  }
  if (!_onScreen(tester, target)) {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
  }
}

/// The target's top in the list's own coordinates: with the one lazy list
/// (plan 340 D-34005) no single scroll offset has every item built, so
/// positions are compared in content space, not viewport space.
double _contentTop(WidgetTester tester, Finder target) {
  final scrollable = tester.state<ScrollableState>(
    find.byType(Scrollable).first,
  );
  return tester.getTopLeft(target).dy + scrollable.position.pixels;
}

void main() {
  for (final side in const [192.0, 227.0]) {
    testWidgets('S-29601 ${side}dp nothing overflows, the first routine shows '
        'at 40 dp', (tester) async {
      await _open(tester, side);

      expect(tester.takeException(), isNull, reason: 'no overflow');
      expect(find.text('Routine 0'), findsOneWidget);
      final rect = tester.getRect(_button('Routine 0'));
      expect(rect.height, 40);
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(
        rect.top,
        greaterThanOrEqualTo(WatchStartScreen.compactEdgeInset),
        reason: 'clear of the round bezel at the top',
      );
      expect(rect.bottom, lessThanOrEqualTo(side));
    });
  }

  testWidgets('S-29602 192dp nothing synced: the sentence, every button '
      'reachable', (tester) async {
    await _open(tester, 192, routines: 0);

    expect(tester.takeException(), isNull);
    expect(find.text(WatchStartScreen.nothingSyncedLabel), findsOneWidget);
    await _reveal(tester, find.text(WatchStartScreen.diagnosticsLabel));
    await _reveal(tester, find.text(SearchOnPhoneHint.label));
    expect(find.text(WatchStartScreen.diagnosticsLabel), findsOneWidget);
    expect(find.text(SearchOnPhoneHint.label), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('S-29603 192dp every button scrolls into view and works, the '
      'grid opens the picker', (tester) async {
    final taps = await _open(tester, 192);

    await _reveal(tester, _button(WatchStartScreen.syncLabel));
    await tester.tap(_button(WatchStartScreen.syncLabel));
    await _reveal(tester, _button(WatchStartScreen.logFoodLabel));
    await tester.tap(_button(WatchStartScreen.logFoodLabel));
    await _reveal(tester, _button(WatchStartScreen.diagnosticsLabel));
    await tester.tap(_button(WatchStartScreen.diagnosticsLabel));
    await tester.pump();

    expect(taps.sync, 1);
    expect(taps.nutrition, 1);
    expect(taps.diagnostics, 1);

    // The grid cell is a Material/InkWell, not a button: tap the label.
    await _reveal(tester, find.text('Cardio'));
    await tester.tap(find.text('Cardio'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byType(WatchExercisePickerScreen), findsOneWidget);
    expect(find.text('Free workout'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'S-29604 192dp the grid first, then the routines, then the buttons',
    (tester) async {
      await _open(tester, 192, routines: 2, everything: false);

      // The grid pushed the second routine below the 192 dp viewport: the
      // whole screen is one lazy list (plan 340 D-34005), and no one scroll
      // offset has all of it built, so each item is revealed right before it
      // is read and its position is taken in the list's own coordinates.
      await _reveal(tester, find.text('Cardio'));
      final grid = _contentTop(tester, find.text('Cardio'));
      await _reveal(tester, _button('Routine 0'));
      final routine = _contentTop(tester, _button('Routine 0'));
      await _reveal(tester, _button('Routine 1'));
      final second = _contentTop(tester, _button('Routine 1'));
      await _reveal(tester, _button(WatchStartScreen.syncLabel));
      final sync = _contentTop(tester, _button(WatchStartScreen.syncLabel));
      expect(grid, lessThan(routine));
      expect(routine, lessThan(second));
      expect(second, lessThan(sync));
      expect(find.text('Free workout'), findsNothing);
      expect(find.text(WatchStartScreen.diagnosticsLabel), findsNothing);
      expect(find.text(SearchOnPhoneHint.label), findsNothing);
    },
  );

  testWidgets(
    'S-29605 192dp compact buttons are exactly 40 dp and inset 8 dp',
    (tester) async {
      await _open(tester, 192, routines: 1, everything: false);

      // The grid pushed the Sync button below the 192 dp viewport.
      await _reveal(tester, _button(WatchStartScreen.syncLabel));

      final sync = tester.getRect(_button(WatchStartScreen.syncLabel));
      expect(sync.height, 40, reason: 'not padded up to the 48 dp tap area');
      expect(sync.left, 8);
      expect(sync.right, 192 - 8);
      final routine = tester.getRect(_button('Routine 0'));
      expect(routine.height, 40);
      // Plan 340 D-34005: Nutrition and the divider now sit between the
      // routines and Sync, so the 4 dp gap is Routine 0 → Nutrition.
      final nutrition = tester.getRect(_button(WatchStartScreen.logFoodLabel));
      expect(nutrition.height, 40);
      expect(nutrition.top - routine.bottom, 4, reason: 'the 4 dp gap');
      expect(sync.top, greaterThan(nutrition.bottom),
          reason: 'the divider and Sync sit after Nutrition');
    },
  );

  testWidgets('S-29605 192dp every compact button is exactly 40 dp', (
    tester,
  ) async {
    await _open(tester, 192);

    for (final label in const [
      WatchStartScreen.syncLabel,
      WatchStartScreen.logFoodLabel,
      WatchStartScreen.diagnosticsLabel,
    ]) {
      await _reveal(tester, _button(label));
      expect(tester.getSize(_button(label)).height, 40, reason: label);
    }
  });

  testWidgets('S-29607 300dp nothing synced: the sentence shows', (
    tester,
  ) async {
    await _open(tester, 300, routines: 0);

    expect(tester.takeException(), isNull);
    // D-31408: the grid is first in the list; at 300 dp the pinned buttons
    // leave the list a small viewport and the sentence is built lazily.
    await _reveal(tester, find.text(WatchStartScreen.nothingSyncedLabel));
    expect(find.text(WatchStartScreen.nothingSyncedLabel), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('S-29606 300dp the roomy layout is unchanged', (tester) async {
    await _open(tester, 300);

    expect(tester.takeException(), isNull);
    // Plan 340 D-34005: the roomy layout is the same one scrolling list as the
    // compact layout, nothing pinned under it — so no Expanded around a
    // ListView any more, just the one list.
    expect(find.byType(ListView), findsOneWidget);
    // D-31408: the grid fills the small viewport; scroll to the routine first.
    // The one lazy list (plan 340 D-34005) disposes what it scrolls past, so
    // each button is revealed right before it is measured.
    await _reveal(tester, _button('Routine 0'));
    expect(tester.getSize(_button('Routine 0')).height, 56);
    await _reveal(tester, _button(WatchStartScreen.syncLabel));
    expect(tester.getSize(_button(WatchStartScreen.syncLabel)).height, 56);
    await _reveal(tester, find.text(SearchOnPhoneHint.label));
    expect(find.text(SearchOnPhoneHint.label), findsOneWidget);
    await _reveal(tester, find.text(WatchStartScreen.diagnosticsLabel));
    expect(find.text(WatchStartScreen.diagnosticsLabel), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
