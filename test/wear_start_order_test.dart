// The Start screen's one scrolling list (plan 340, D-34005) and the
// missing-routine notice the shell's arrivals clear (plan 340, D-34006).
//
// Scenario mapping:
//   S-34001 roomy: everything on, the list in the Apple Start order, nothing
//            pinned under it
//   S-34001 compact: the same order read in content space on a 192 dp round
//            screen, and no Sync offer leaves the divider and Sync out
//   S-34013 the notice clears when the revision changes, in either direction
//
// Mock-first: a plain screen build, no channels, no real `Future.delayed`
// inside `testWidgets` (FakeAsync would hang on it). Explicit pumps only.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/start/watch_phone_status.dart';
import 'package:omnitrain/watch/start/watch_planned_catalog.dart';
import 'package:omnitrain/watch/start/watch_routine_catalog.dart';
import 'package:omnitrain/watch/start/watch_session_start_paths.dart';
import 'package:omnitrain/watch/start/watch_start_screen.dart';

class _Paths extends WatchSessionStartPaths {
  _Paths(
    this._list, {
    required super.engine,
    required super.store,
    this.plans = const [],
  });

  final List<WatchRoutine> _list;

  @override
  List<WatchRoutine> get routines => _list;

  /// Faked the short way: the getter is the only thing the screen's planned
  /// button reads, so a list handed here is startable without a synced
  /// `planned_down` catalog.
  final List<WatchPlannedSession> plans;

  @override
  List<WatchPlannedSession> get startablePlannedSessions => plans;
}

WatchRoutine _routine(String name) => WatchRoutine(
  routineId: name,
  name: name,
  updatedAt: DateTime.utc(2026),
  segments: const [],
);

Future<void> _open(
  WidgetTester tester,
  Size size, {
  int routines = 4,
  bool everything = true,
  List<WatchPlannedSession> plans = const [],
  WatchPhoneStatus? status,
  String? phoneProblem,
  String? syncNotice,
  bool healthAccessOff = false,
  bool withSync = true,
  int revision = 0,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final store = InMemoryWatchSessionStore();
  final engine = WatchSessionEngine(store, onEmit: (_) async {});
  final paths = _Paths(
    [for (var i = 0; i < routines; i++) _routine('Routine $i')],
    engine: engine,
    store: store,
    plans: plans,
  )..phoneReachable = everything;
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(useMaterial3: true, brightness: Brightness.dark),
      home: WatchStartScreen(
        paths: paths,
        onRequestSync: withSync ? () {} : null,
        onOpenNutrition: () {},
        onOpenDiagnostics: everything ? () {} : null,
        phoneStatus: status,
        phoneProblem: phoneProblem,
        syncNotice: syncNotice,
        healthAccessOff: healthAccessOff,
        revision: revision,
      ),
    ),
  );
  await tester.pump();
}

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

/// The list in the order the Apple Start screen shows it (plan 340 D-34005).
List<Finder> _expectedOrder() => [
  find.text('Cardio'),
  find.text('Routine 0'),
  find.text(WatchStartScreen.logFoodLabel),
  find.byKey(WatchStartScreen.syncDividerKey),
  find.text(WatchStartScreen.syncLabel),
  find.byKey(WatchStartScreen.phoneStatusKey),
  find.byKey(WatchStartScreen.phoneProblemKey),
  find.byKey(WatchStartScreen.syncNoticeKey),
  find.byKey(WatchStartScreen.healthAccessKey),
  find.text(WatchStartScreen.diagnosticsLabel),
  find.text(SearchOnPhoneHint.label),
];

void main() {
  testWidgets('S-34001 the order, roomy: everything on, one list, nothing '
      'pinned under it', (tester) async {
    await _open(
      tester,
      const Size(400, 3000),
      routines: 1,
      status: const WatchPhoneStatus(WatchPhoneReachability.reachable),
      phoneProblem: WatchStartConnectionCopy.syncNoAnswerLabel,
      syncNotice: WatchStartConnectionCopy.waiting(2),
      healthAccessOff: true,
    );

    final expected = _expectedOrder();
    var previous = tester.getTopLeft(expected.first).dy;
    for (final target in expected.skip(1)) {
      final dy = tester.getTopLeft(target).dy;
      expect(previous, lessThan(dy), reason: '$target sits below the last');
      previous = dy;
    }
    expect(find.byType(ListView), findsOneWidget);
    // Nothing pins the list under itself: the pre-list layout held it in an
    // `Expanded` of a `Column`. The screen's own hint rows use `Expanded`
    // inside the list, so the check is the list's ancestors, not the screen's
    // whole tree.
    expect(
      find.ancestor(
        of: find.byType(ListView),
        matching: find.byType(Expanded),
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('S-34001 the order, compact: the same order in content space',
      (tester) async {
    await _open(
      tester,
      const Size(192, 192),
      routines: 1,
      status: const WatchPhoneStatus(WatchPhoneReachability.reachable),
      phoneProblem: WatchStartConnectionCopy.syncNoAnswerLabel,
      syncNotice: WatchStartConnectionCopy.waiting(2),
      healthAccessOff: true,
    );

    final expected = _expectedOrder();
    double? previous;
    for (final target in expected) {
      // Reveal each in turn: a later reveal disposes the items above the
      // viewport, so read while it is built — the content top is
      // scroll-invariant, so the remembered value still compares.
      await _reveal(tester, target);
      final top = _contentTop(tester, target);
      if (previous != null) {
        expect(previous, lessThan(top), reason: '$target sits below the last');
      }
      previous = top;
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('S-34001 compact, no Sync offer: the divider and Sync are out, '
      'Nutrition stays', (tester) async {
    await _open(tester, const Size(192, 192), routines: 1, withSync: false);

    await _reveal(tester, find.text(WatchStartScreen.logFoodLabel));
    expect(find.text(WatchStartScreen.logFoodLabel), findsOneWidget);

    // Scroll past where the divider and Sync would sit, so the list has built
    // the slots they would occupy.
    await _reveal(tester, find.text(SearchOnPhoneHint.label));
    expect(find.byKey(WatchStartScreen.syncDividerKey), findsNothing);
    expect(find.text(WatchStartScreen.syncLabel), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('S-34013 the notice clears on an arrival, in either direction',
      (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(400, 3000);
    addTearDown(tester.view.reset);
    final store = InMemoryWatchSessionStore();
    final engine = WatchSessionEngine(store, onEmit: (_) async {});
    // `Routine 0` is shown but never synced into the store's catalog, so the
    // start throws and the sentence shows.
    final paths = _Paths([_routine('Routine 0')], engine: engine, store: store)
      ..phoneReachable = true;
    var revision = 0;

    Future<void> rebuild() async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true, brightness: Brightness.dark),
          home: WatchStartScreen(
            paths: paths,
            onRequestSync: () {},
            revision: revision,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
    }

    Future<void> tapRoutine() async {
      await tester.tap(find.text('Routine 0'));
      await tester.pump();
      await tester.pump();
    }

    final notice = find.text(WatchStartScreen.routineMissingLabel);

    await rebuild();
    await tapRoutine();
    expect(notice, findsOneWidget);

    // The same revision keeps the sentence.
    await rebuild();
    expect(notice, findsOneWidget);

    // An arrival — the revision moves — clears it.
    revision++;
    await rebuild();
    expect(notice, findsNothing);

    // A second missing start says so again, and any change clears it, even a
    // smaller one (the shell never rewinds, but the screen does not care).
    await tapRoutine();
    expect(notice, findsOneWidget);
    revision = 0;
    await rebuild();
    expect(notice, findsNothing);
    expect(tester.takeException(), isNull);
  });
}
