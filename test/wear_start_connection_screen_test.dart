// The Start screen's one line about the phone (plan 322, S-32202).
//
// Scenario mapping:
//   S-32202 300 dp, unknown or null: no status line, neither sentence
//   S-32202 300 dp, reachable: `Phone connected` (and the mirror)
//   S-32202 192 dp: the line fits, sits above the phone hint, Sync still taps
//   S-32202 300 dp: the status line is the last list item of the roomy layout
//
// Mock-first: a plain screen build, no channels, no real `Future.delayed`
// inside `testWidgets` (FakeAsync would hang on it). Explicit pumps only.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/start/watch_phone_status.dart';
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
  WatchPhoneStatus? phoneStatus,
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
        phoneStatus: phoneStatus,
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

/// Lets a scroll animation run out on the fake clock: a drag starts a ballistic
/// scroll that needs simulated time, never `pumpAndSettle`.
Future<void> _letScrollRest(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

/// Scrolls [target] into the list's viewport and then fully on screen: a
/// partly visible line can still be read, but a position comparison wants
/// everything measured the same way. Scrolls down first, then back up, so a
/// target above the current scroll reads again too.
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

void main() {
  testWidgets('S-32202 300dp unknown and null say nothing', (tester) async {
    for (final status in const <WatchPhoneStatus?>[
      null,
      WatchPhoneStatus(WatchPhoneReachability.unknown),
    ]) {
      await _open(tester, 300, routines: 1, phoneStatus: status);
      expect(find.byKey(WatchStartScreen.phoneStatusKey), findsNothing);
      expect(find.text(WatchStartConnectionCopy.connectedLabel), findsNothing);
      expect(
        find.text(WatchStartConnectionCopy.unreachableLabel),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('S-32202 300dp reachable says Phone connected', (tester) async {
    await _open(
      tester,
      300,
      routines: 2,
      phoneStatus: const WatchPhoneStatus(WatchPhoneReachability.reachable),
    );

    await _reveal(tester, find.byKey(WatchStartScreen.phoneStatusKey));
    expect(find.byKey(WatchStartScreen.phoneStatusKey), findsOneWidget);
    expect(find.text(WatchStartConnectionCopy.connectedLabel), findsOneWidget);
    expect(find.text(WatchStartConnectionCopy.unreachableLabel), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('S-32202 300dp unreachable says Phone not reachable', (
    tester,
  ) async {
    await _open(
      tester,
      300,
      routines: 2,
      phoneStatus: const WatchPhoneStatus(WatchPhoneReachability.unreachable),
    );

    await _reveal(tester, find.byKey(WatchStartScreen.phoneStatusKey));
    expect(find.byKey(WatchStartScreen.phoneStatusKey), findsOneWidget);
    expect(
      find.text(WatchStartConnectionCopy.unreachableLabel),
      findsOneWidget,
    );
    expect(find.text(WatchStartConnectionCopy.connectedLabel), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'S-32202 192dp status line plus Sync, Log food, Diagnostics and the phone '
    'hint; the line is above the hint and Sync still taps',
    (tester) async {
      final taps = await _open(
        tester,
        192,
        everything: true,
        phoneStatus: const WatchPhoneStatus(WatchPhoneReachability.reachable),
      );

      expect(tester.takeException(), isNull, reason: 'no overflow');
      await _reveal(tester, find.byKey(WatchStartScreen.phoneStatusKey));
      await _reveal(tester, find.text(SearchOnPhoneHint.label));
      expect(
        tester.getTopLeft(find.byKey(WatchStartScreen.phoneStatusKey)).dy,
        lessThan(tester.getTopLeft(find.text(SearchOnPhoneHint.label)).dy),
        reason: 'the status line sits before the hint in the list',
      );
      expect(tester.takeException(), isNull);

      await _reveal(tester, _button(WatchStartScreen.syncLabel));
      await tester.tap(_button(WatchStartScreen.syncLabel));
      await tester.pump();
      expect(taps.sync, 1, reason: 'the status line does not cover it');
    },
  );

  testWidgets(
    'S-32202 300dp the status line is the last list item of the roomy layout',
    (tester) async {
      await _open(
        tester,
        300,
        routines: 2,
        phoneStatus: const WatchPhoneStatus(WatchPhoneReachability.reachable),
      );

      await _reveal(tester, find.byKey(WatchStartScreen.phoneStatusKey));
      expect(
        tester.getTopLeft(find.byKey(WatchStartScreen.phoneStatusKey)).dy,
        greaterThan(tester.getTopLeft(_button('Routine 1')).dy),
        reason: 'the status line comes after the second routine',
      );
      expect(tester.takeException(), isNull);
    },
  );
}
